import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:studio_music_sources/studio_music_sources.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_state.dart';
import '../data/models.dart';
import '../playback/models.dart';
import 'comments_dialog.dart';
import 'dialogs.dart';
import 'lyrics_dialog.dart';
import 'lyrics_settings_dialog.dart';
import 'account_dialog.dart';
import 'backup_dialog.dart';
import 'catalogue_dialog.dart';
import 'song_dialog.dart';
import 'widgets.dart';
import 'cover_dialog.dart';
import 'external_playlist_dialog.dart';
import 'versions_dialog.dart';
import 'public_list_dialog.dart';
import 'queue_actions.dart';
import 'preferences_dialog.dart';

const sourceRowActions = [
  RowAction('play', '播放', PhosphorIconsRegular.play),
  RowAction('next', '下一首播放', PhosphorIconsRegular.queue),
  RowAction('queue', '加入播放队列', PhosphorIconsRegular.listPlus),
  RowAction('playlist', '加入歌单', PhosphorIconsRegular.playlist),
  RowAction('parts', '分 P 与来源详情', PhosphorIconsRegular.listNumbers),
  RowAction('song', '歌曲资料与版本', PhosphorIconsRegular.musicNotes),
  RowAction('comments', '查看评论', PhosphorIconsRegular.chatCircle),
  RowAction('creator', '查看作者', PhosphorIconsRegular.user),
  RowAction('url', '打开来源页面', PhosphorIconsRegular.arrowSquareOut),
];

class MusicActions {
  MusicActions(
    this.context,
    this.app, {
    this.onFloating,
    this.onUnlock,
    this.onReset,
    this.onSearch,
  });
  final BuildContext context;
  final AppState app;
  final Future<void> Function()? onFloating;
  final Future<void> Function()? onUnlock;
  final Future<void> Function()? onReset;
  final Future<void> Function()? onSearch;
  Future<void> searchMusic() async {
    if (onSearch != null) {
      await onSearch!();
    } else {
      app.navigate(AppPage.search);
    }
  }

  void message(String text) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> perform(FutureOr<void> Function() operation) async {
    try {
      await operation();
    } catch (failure) {
      message(readableError(failure));
    }
  }

  Future<void> playItems(
    List<PlaybackItem> items, {
    String? groupTitle,
    int start = 0,
  }) => perform(() async {
    await submitQueue(
      context,
      app.playback,
      items,
      (item) => item,
      groupTitle: groupTitle,
      start: start,
    );
  });
  Future<void> queueRows(
    List<LibraryRow> rows, {
    bool append = false,
    String? groupTitle,
    String? playlistTitle,
    String query = '',
    String sort = 'manual',
    String? startId,
  }) => perform(() async {
    final playable = rows.where(app.canQueueRow).toList();
    await submitQueue<LibraryRow>(
      context,
      app.playback,
      playable,
      app.rowItem,
      omitted: rows.length - playable.length,
      groupTitle: groupTitle,
      start: startId == null
          ? 0
          : playable.indexWhere((row) => row.id == startId),
      continuePlaylist: playlistTitle == null
          ? null
          : (snapshot, start) => app.playback.playPlaylist(
              snapshot
                  .map(
                    (row) => (
                      songId: row.song.id,
                      memberId: row.member?.id,
                      pinnedVersionId: row.member?.pinnedVersionId,
                    ),
                  )
                  .toList(),
              title: playlistTitle,
              query: query,
              sort: sort,
              start: start,
            ),
      operation: append ? QueueOperation.append : QueueOperation.replace,
    );
  });

  Future<void> addItems(List<PlaybackItem> items, {bool next = false}) =>
      perform(() async {
        await submitQueue(
          context,
          app.playback,
          items,
          (item) => item,
          operation: next ? QueueOperation.next : QueueOperation.append,
        );
      });
  Future<void> playSource(MediaEntry entry) =>
      playOne(PlaybackItem.source(entry));
  Future<void> playingComments() => showPlayingComments(context, app);
  Future<void> playOne(PlaybackItem item) => perform(() async {
    final previous = app.playback.preparationRevision;
    final success = await submitQueue(
      context,
      app.playback,
      [item],
      (item) => item,
      operation: QueueOperation.play,
    );
    if (!success &&
        app.playback.preparationRevision == previous + 1 &&
        app.playback.error != null) {
      message(app.playback.error!);
    }
  });
  Future<void> playChart(CatalogueSong song) =>
      playOne(PlaybackItem.chart(song));

  Future<void> correctChart({bool failed = false}) => perform(() async {
    final player = app.playback;
    final item = failed ? player.failedItem : player.committed?.item;
    final song = item?.catalogue;
    if (song == null || player.preparing) return;
    final request = player.preparationRevision;
    final revision = player.queueRevision;
    final id = player.queue.currentId;
    final entry = await chooseCatalogueSource(context, app, song);
    if (entry == null ||
        !context.mounted ||
        request != player.preparationRevision ||
        revision != player.queueRevision ||
        failed && !player.canRetry) {
      return;
    }
    app.library.selectCatalogueSource(song, entry);
    app.changed();
    if (failed) {
      await player.retryFailed();
    } else if (id != null) {
      await player.select(
        id,
        exactEntry: entry.withTitle(
          song.title,
          singers: song.artists,
          artwork: song.artwork,
        ),
      );
    }
  });
  Future<void> chooseChartSource(
    CatalogueSong song, {
    bool play = false,
    bool favorite = false,
    String? playlist,
  }) => perform(() async {
    final entry = await chooseCatalogueSource(context, app, song);
    if (entry == null) return;
    final saved = app.library.selectCatalogueSource(
      song,
      entry,
      favorite: favorite,
      playlistId: playlist,
    );
    app.changed();
    if (play) {
      await playOne(app.songItem(saved));
    } else {
      message('已保存关联版本');
    }
  });
  Future<void> addPlaylist() => perform(() async {
    final name = await askText(context, title: '新建歌单', label: '歌单名称');
    if (name == null || !context.mounted) return;
    final id = app.library.createPlaylist(name);
    app.navigate(AppPage.playlist, playlist: id);
  });
  Future<void> addSourceToPlaylist(MediaEntry entry) => perform(() async {
    final target = await choosePlaylist(context, app);
    if (target == null) return;
    final exact = !entry.ref.exact ? await app.metadata(entry.ref) : entry;
    if (!context.mounted) return;
    app.library.addSources([exact], playlistId: target);
    app.changed();
    message('已加入歌单');
  });
  Future<void> addSourcesToPlaylist(List<MediaEntry> entries) =>
      perform(() async {
        final target = await choosePlaylist(context, app);
        if (target == null || !context.mounted) return;
        final exact = <MediaEntry>[];
        for (final entry in entries) {
          exact.add(!entry.ref.exact ? await app.metadata(entry.ref) : entry);
        }
        if (!context.mounted) return;
        app.library.addSources(exact, playlistId: target);
        app.changed();
        message('已将 ${entries.length} 首加入歌单');
      });
  Future<void> addSongToPlaylist(LibrarySong song) => perform(() async {
    final target = await choosePlaylist(context, app);
    if (target == null) return;
    app.library.addMember(target, song.id);
    app.changed();
    message('已加入歌单');
  });
  Future<void> addChartsToPlaylist(List<CatalogueSong> songs) =>
      perform(() async {
        final target = await choosePlaylist(context, app);
        if (target == null || !context.mounted) return;
        app.library.addChartSongs(songs, target);
        app.changed();
        message('已将 ${songs.length} 首加入歌单');
      });
  Future<void> openExternalPlaylistLink({String? initial}) =>
      showExternalPlaylistLinkDialog(context, app, this, initial: initial);

  Future<void> linkInput({String? initial}) => perform(() async {
    final input =
        initial ??
        await askText(
          context,
          title: '粘贴来源链接',
          label: '歌单或 B站视频链接',
          hint: '网易云 / QQ 音乐 / Apple Music 歌单链接，或 BV 号 / 收藏夹',
          action: '读取',
        );
    if (input == null || !context.mounted) return;
    if (extractExternalPlaylistUrl(input) != null) {
      await app.openExternalPlaylistInput(input);
      return;
    }
    if (Uri.tryParse(input)?.host == 'space.bilibili.com') {
      final reference = identifyPublicList(input);
      if (context.mounted) {
        await showPublicListDialog(
          context,
          app,
          reference: reference,
          input: input,
        );
      }
      return;
    }
    final entry = await app.resolveInput(input);
    if (!context.mounted) return;
    if (entry.parts.length > 1) {
      await showPartsDialog(context, app, entry);
    } else {
      await playSource(entry);
    }
  });
  Future<void> actSource(String id, MediaEntry entry) => perform(() async {
    switch (id) {
      case 'play':
        await playSource(entry);
      case 'next' || 'queue':
        await addItems([PlaybackItem.source(entry)], next: id == 'next');
      case 'playlist':
        await addSourceToPlaylist(entry);
      case 'parts':
        final full = await app.metadata(entry.ref);
        if (context.mounted) await showPartsDialog(context, app, full);
      case 'song':
        final saved = await app.saveEntry(entry);
        if (context.mounted) await showSongEditor(context, app, saved.id);
      case 'comments':
        if (context.mounted) await showCommentsDialog(context, app, entry);
      case 'creator':
        if (entry.uploaderId?.isNotEmpty == true) {
          app.navigate(
            AppPage.creator,
            author: Creator(
              entry.uploaderId!,
              entry.uploader ?? '作者',
              provider: entry.ref.provider,
            ),
          );
        }
      case 'url':
        if (!await launchUrl(
          Uri.parse(entry.sourceUrl),
          mode: LaunchMode.externalApplication,
        )) {
          message('无法打开来源页面');
        }
    }
  });
  Future<void> actSong(String id, LibrarySong song, {PlaylistMember? member}) =>
      perform(() async {
        final item = app.songItem(
          song,
          pinnedVersionId: member?.pinnedVersionId,
          playlistMemberId: member?.id,
        );
        MediaEntry? sourceEntry() {
          final versionId = member?.pinnedVersionId ?? song.defaultVersionId;
          final version = versionId == null
              ? app.library.versions(song.id).firstOrNull
              : app.library.version(versionId);
          return version?.entry;
        }

        switch (id) {
          case 'play':
            await playOne(item);
          case 'next' || 'queue':
            await addItems([item], next: id == 'next');
          case 'playlist':
            await addSongToPlaylist(song);
          case 'song':
            if (context.mounted) await showSongEditor(context, app, song.id);
          case 'versions':
            if (context.mounted) {
              await versions(songId: song.id, member: member);
            }
          case 'pin':
            if (member != null && context.mounted) {
              await versions(songId: song.id, member: member);
            }
          case 'remove':
            if (member != null) {
              app.library.removeMember(member.id);
              app.changed();
            }
          case 'unfavorite':
            app.library.setFavorite(song.id, false);
            app.changed();
          case 'url':
            final entry = sourceEntry();
            if (entry != null) {
              await launchUrl(
                Uri.parse(entry.sourceUrl),
                mode: LaunchMode.externalApplication,
              );
            }
          case 'copy':
            final entry = sourceEntry();
            if (entry != null) {
              await Clipboard.setData(ClipboardData(text: entry.sourceUrl));
              message('已复制来源链接');
            }
          case 'creator':
            final entry = sourceEntry();
            if (entry?.uploaderId != null) {
              app.navigate(
                AppPage.creator,
                author: Creator(
                  entry!.uploaderId!,
                  entry.uploader ?? song.artists.join(' / '),
                  provider: entry.ref.provider,
                ),
              );
            }
        }
      });
  Future<void> renamePlaylist(LibraryPlaylist list) => perform(() async {
    final name = await askText(
      context,
      title: '修改歌单名称',
      label: '歌单名称',
      initial: list.name,
    );
    if (name != null) {
      app.library.renamePlaylist(list.id, name);
      app.changed();
    }
  });
  Future<void> deletePlaylist(LibraryPlaylist list) => perform(() async {
    final linked = app.library
        .syncLinks()
        .where((link) => link['targetId'] == list.id)
        .length;
    if (!await confirmAction(
      context,
      title: '删除「${list.name}」？',
      detail:
          '删除歌单及其中 ${list.count} 个成员。歌曲仍可保留在其他歌单和收藏中。'
          '${linked == 0 ? '' : '\n同时解除 $linked 个收藏夹关联，不修改 B站收藏夹内容。'}',
      action: '删除歌单',
      danger: true,
    )) {
      return;
    }
    app.library.deletePlaylist(list.id);
    app.navigate(AppPage.favorites);
  });
  Future<void> setCover(LibraryPlaylist list) =>
      collectionCover(playlist: list);
  Future<void> lyrics() async {
    if (context.mounted) await showLyricsPicker(context, app);
  }

  Future<void> calibration() async {
    if (context.mounted) await showLyricsCalibration(context, app);
  }

  Future<void> lyricsSettings() async {
    if (context.mounted) await showLyricsSettings(context, app);
  }

  Future<void> floatingSettings() async {
    if (context.mounted) {
      await showLyricsSettings(
        context,
        app,
        floating: true,
        unlock: onUnlock,
        reset: onReset,
      );
    }
  }

  Future<void> sleep() async {
    if (context.mounted) await showSleepDialog(context, app);
  }

  Future<void> quality() async {
    if (context.mounted) await showQualityDialog(context, app);
  }

  Future<void> account() async {
    if (context.mounted) await showAccountDialog(context, app);
  }

  Future<void> remoteFavorites() async {
    if (context.mounted) await showRemoteFavorites(context, app);
  }

  Future<void> backups() async {
    if (context.mounted) await showBackupDialog(context, app);
  }

  Future<void> song(String id) async {
    if (context.mounted) await showSongEditor(context, app, id);
  }

  Future<void> versions({String? songId, PlaylistMember? member}) async {
    if (context.mounted) {
      await showPlaybackVersions(context, app, songId: songId, member: member);
    }
  }

  Future<void> playingCatalogue() async {
    final lease = app.playback.committed;
    final ref = lease?.entry?.ref;
    final songId =
        lease?.item.songId ??
        (ref == null ? null : app.library.versionForRef(ref)?.songId);
    if (songId != null && context.mounted) {
      await showSongCatalogue(context, app, songId);
    }
  }

  Future<void> collectionCover({LibraryPlaylist? playlist}) async {
    if (context.mounted) {
      await showCoverEditor(context, app, playlist: playlist);
    }
  }

  Future<void> preferences() async {
    if (context.mounted) await showBrowsePreferences(context, app);
  }
}
