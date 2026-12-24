import 'dart:async';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:studio_music_sources/studio_music_sources.dart';

import '../app_state.dart';
import 'actions.dart';
import 'dialogs.dart';
import 'desktop_dropdown.dart';
import 'choice_dialog.dart';
import 'dialog_focus.dart';
import 'theme.dart';
import 'widgets.dart';

const androidPlatformChannel = MethodChannel('bilimusic/android_platform');

Future<Uint8List> renderQrPngBytes(String data, {int size = 720}) async {
  final padding = (size * 0.1).roundToDouble();
  final qrSize = size - padding * 2;
  final painter = QrPainter(
    data: data,
    version: QrVersions.auto,
    gapless: true,
    eyeStyle: const QrEyeStyle(
      eyeShape: QrEyeShape.square,
      color: Color(0xFF000000),
    ),
    dataModuleStyle: const QrDataModuleStyle(
      dataModuleShape: QrDataModuleShape.square,
      color: Color(0xFF000000),
    ),
  );
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    ui.Paint()..color = const Color(0xFFFFFFFF),
  );
  canvas.save();
  canvas.translate(padding, padding);
  painter.paint(canvas, ui.Size.square(qrSize));
  canvas.restore();
  final picture = recorder.endRecording();
  ui.Image? image;
  try {
    image = await picture.toImage(size, size);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) {
      throw const FormatException('无法生成二维码图片');
    }
    return byteData.buffer.asUint8List(
      byteData.offsetInBytes,
      byteData.lengthInBytes,
    );
  } finally {
    image?.dispose();
    picture.dispose();
  }
}

Future<void> showAccountDialog(BuildContext context, AppState app) =>
    showMusicSheetOrDialog<void>(context, (_) => _AccountDialog(app: app));

class _AccountDialog extends StatefulWidget {
  const _AccountDialog({required this.app});
  final AppState app;
  @override
  State<_AccountDialog> createState() => _AccountState();
}

class _AccountState extends State<_AccountDialog> {
  QrChallenge? challenge;
  Timer? timer;
  CancelToken? token;
  bool busy = false;
  bool polling = false;
  bool savingQr = false;
  bool _managingAccount = false;
  bool _confirmingAccount = false;
  String status = 'waiting';
  String? error;
  String? saveNotice;
  String? saveError;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    if (widget.app.account == null) start();
  }

  Future<void> start() async {
    timer?.cancel();
    token?.cancel();
    final current = ++generation;
    final request = token = CancelToken();
    setState(() {
      busy = true;
      challenge = null;
      error = null;
      saveNotice = null;
      saveError = null;
      status = 'waiting';
    });
    try {
      final result = await widget.app.source.beginQr(cancelToken: request);
      if (!mounted || current != generation) return;
      setState(() => challenge = result);
      timer = Timer.periodic(const Duration(seconds: 2), (_) => poll(current));
    } catch (failure) {
      if (mounted && current == generation) {
        setState(() => error = readableError(failure));
      }
    } finally {
      if (mounted && current == generation) setState(() => busy = false);
    }
  }

  Future<void> _refreshAccount() async {
    if (_managingAccount || _confirmingAccount) return;
    setState(() {
      _managingAccount = true;
      error = null;
    });
    try {
      await widget.app.checkAccount(keepAccountOnFailure: true);
      if (!mounted) return;
      error =
          widget.app.accountError ??
          (widget.app.account == null ? '登录已失效，请重新扫码。' : null);
    } finally {
      if (mounted) setState(() => _managingAccount = false);
    }
  }

  Future<void> _endSession({required bool switchAccount}) async {
    if (_managingAccount || _confirmingAccount) return;
    _confirmingAccount = true;
    try {
      final confirmed = await confirmAction(
        context,
        title: switchAccount ? '切换 B站账号？' : '退出 B站账号？',
        detail: switchAccount
            ? '将退出当前账号并显示登录二维码。本地歌库和已有收藏夹关联会保留。'
            : '此设备将退出 B站账号，本地歌库和已有收藏夹关联不会删除。',
        action: switchAccount ? '退出并扫码' : '退出账号',
        danger: true,
      );
      if (!mounted || !confirmed) return;
      setState(() {
        _managingAccount = true;
        error = null;
      });
      await widget.app.logout();
      if (!mounted) return;
      if (switchAccount) {
        await start();
      } else {
        Navigator.of(context).pop();
      }
    } catch (failure) {
      if (mounted) error = readableError(failure);
    } finally {
      _confirmingAccount = false;
      if (mounted) setState(() => _managingAccount = false);
    }
  }

  Future<void> saveQrToGallery() async {
    final activeChallenge = challenge;
    if (savingQr || activeChallenge == null || status == 'expired') return;
    final current = generation;
    setState(() {
      savingQr = true;
      saveNotice = null;
      saveError = null;
    });
    try {
      final bytes = await renderQrPngBytes(activeChallenge.url);
      if (!mounted || current != generation) return;
      final saved = await androidPlatformChannel.invokeMethod<bool>(
        'save_image_to_gallery',
        {
          'bytes': bytes,
          'fileName':
              'bilimusic-bilibili-qr-${DateTime.now().millisecondsSinceEpoch}.png',
          'mimeType': 'image/png',
        },
      );
      if (!mounted || current != generation) return;
      if (saved == true) {
        mobileHapticSelection();
        setState(() {
          saveNotice = '二维码已保存到系统相册（Pictures/BiLiMusic），请打开哔哩哔哩 App 扫码。';
        });
      } else {
        setState(() {
          saveError = '未能将二维码保存到相册，可直接截屏后在哔哩哔哩 App 扫一扫中从相册选取。';
        });
      }
    } on PlatformException catch (failure) {
      if (!mounted || current != generation) return;
      setState(() {
        saveError = failure.code == 'permission_denied'
            ? '未授予相册存储权限，无法保存二维码；也可直接截屏后在哔哩哔哩 App 相册中识别。'
            : '保存二维码失败（${failure.message ?? failure.code}），可直接截屏后在哔哩哔哩 App 相册中识别。';
      });
    } on MissingPluginException {
      if (!mounted || current != generation) return;
      setState(() {
        saveError = '当前环境不支持直接保存到相册，请先截屏后在哔哩哔哩 App 扫一扫中从相册选取。';
      });
    } catch (failure) {
      if (!mounted || current != generation) return;
      setState(() {
        saveError = '保存二维码失败（${readableError(failure)}），请先截屏后在哔哩哔哩 App 相册中识别。';
      });
    } finally {
      if (mounted && current == generation) setState(() => savingQr = false);
    }
  }

  Future<void> poll(int current) async {
    if (polling || challenge == null || !mounted || current != generation) {
      return;
    }
    polling = true;
    try {
      final result = await widget.app.source.pollQr(
        challenge!.key,
        cancelToken: token,
      );
      if (!mounted || current != generation) return;
      setState(() {
        status = result.status;
        if (result.status == 'expired') {
          saveNotice = null;
        }
      });
      if (result.status == 'expired') timer?.cancel();
      if (result.cookie != null && result.status == 'success') {
        timer?.cancel();
        await widget.app.acceptCookie(result.cookie!);
        if (mounted && current == generation) setState(() {});
      }
    } catch (failure) {
      if (mounted && current == generation) {
        timer?.cancel();
        setState(() => error = readableError(failure));
      }
    } finally {
      polling = false;
    }
  }

  @override
  void dispose() {
    ++generation;
    token?.cancel();
    timer?.cancel();
    super.dispose();
  }

  Widget _mobileQrGuide(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const steps = [
      '点击上方「保存二维码到相册」',
      '打开哔哩哔哩 App → 扫一扫 → 右下角「相册」',
      '选取刚保存的二维码并确认登录，再切回本应用',
    ];
    return Container(
      key: const ValueKey('account-mobile-qr-guide'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.musicSoftSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                PhosphorIconsRegular.deviceMobile,
                size: 16,
                color: colors.secondary,
              ),
              const SizedBox(width: 6),
              Text(
                '单台手机扫码步骤',
                style: theme.textTheme.titleMedium?.copyWith(fontSize: 13.5),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final (index, step) in steps.indexed)
            Padding(
              padding: EdgeInsets.only(top: index == 0 ? 0 : 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 18,
                    height: 18,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: colors.secondaryContainer,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '${index + 1}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: colors.secondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(step, style: theme.textTheme.bodySmall)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mobile = !isDesktopPlatform || isCompactScreen(context);
    final qrReady =
        !busy && challenge != null && status != 'expired' && error == null;
    return MusicDialog(
      title: 'B站账号',
      width: 500,
      height: mobile ? 660 : 570,
      mobileSheet: true,
      body: widget.app.account != null
          ? Center(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Artwork(
                      widget.app.account!.avatar,
                      size: 88,
                      radius: 44,
                      label: '账号头像',
                      placeholder: PhosphorIconsRegular.userCircle,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      widget.app.account!.name,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 12),
                    const Text('此设备已登录。', textAlign: TextAlign.center),
                    const SizedBox(height: 28),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        OutlinedButton(
                          key: const ValueKey('account-refresh'),
                          onPressed: _managingAccount ? null : _refreshAccount,
                          child: const Text('刷新账号'),
                        ),
                        OutlinedButton(
                          key: const ValueKey('account-switch'),
                          onPressed: _managingAccount
                              ? null
                              : () => _endSession(switchAccount: true),
                          child: const Text('切换账号'),
                        ),
                        TextButton(
                          key: const ValueKey('account-logout'),
                          onPressed: _managingAccount
                              ? null
                              : () => _endSession(switchAccount: false),
                          child: const Text('退出此设备账号'),
                        ),
                      ],
                    ),
                    if (_managingAccount || error != null)
                      ResourceNotice(busy: _managingAccount, error: error),
                  ],
                ),
              ),
            )
          : SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    mobile
                        ? '使用哔哩哔哩 App 扫码，或保存二维码到相册后在相册识别登录。'
                        : '使用哔哩哔哩 App 扫码，并在手机上确认。',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 18),
                  Center(
                    child: busy
                        ? const SizedBox.square(
                            dimension: 204,
                            child: Center(child: CircularProgressIndicator()),
                          )
                        : qrReady
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: ColoredBox(
                              color: Colors.white,
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: QrImageView(
                                  data: challenge!.url,
                                  size: mobile ? 196 : 220,
                                  backgroundColor: Colors.white,
                                ),
                              ),
                            ),
                          )
                        : const SizedBox.square(
                            dimension: 204,
                            child: Center(
                              child: Icon(
                                PhosphorIconsRegular.qrCode,
                                size: 72,
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    error ??
                        switch (status) {
                          'scanned' => '已扫码，请在手机上确认',
                          'expired' => '二维码已过期，请刷新后重试',
                          'success' => '正在保存此设备的登录会话',
                          _ => '等待扫码',
                        },
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  if (mobile) ...[
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        FilledButton.icon(
                          key: const ValueKey('account-save-qr'),
                          style: mobilePillButtonStyle(
                            context,
                            filled: true,
                            height: 48,
                          ),
                          onPressed: qrReady && !savingQr
                              ? saveQrToGallery
                              : null,
                          icon: savingQr
                              ? SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onPrimary,
                                  ),
                                )
                              : const Icon(
                                  PhosphorIconsRegular.downloadSimple,
                                  size: 18,
                                ),
                          label: Text(savingQr ? '正在保存…' : '保存二维码到相册'),
                        ),
                        if (!busy)
                          OutlinedButton.icon(
                            style: mobilePillButtonStyle(context, height: 48),
                            onPressed: start,
                            icon: const Icon(
                              PhosphorIconsRegular.arrowsClockwise,
                              size: 17,
                            ),
                            label: const Text('刷新二维码'),
                          ),
                      ],
                    ),
                    if (saveNotice != null || saveError != null) ...[
                      const SizedBox(height: 8),
                      ResourceNotice(
                        busy: false,
                        error: saveError,
                        message: saveNotice,
                      ),
                    ],
                    const SizedBox(height: 14),
                    _mobileQrGuide(context),
                  ] else if (!busy)
                    Center(
                      child: OutlinedButton(
                        onPressed: start,
                        child: const Text('刷新二维码'),
                      ),
                    ),
                  const SizedBox(height: 16),
                  Text(
                    '登录凭据由系统安全存储保存，不会包含在资料备份中。',
                    style: Theme.of(context).textTheme.bodySmall,
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
    );
  }
}

Future<void> showRemoteFavorites(BuildContext context, AppState app) async {
  if (app.account == null) {
    await showAccountDialog(context, app);
    if (!context.mounted || app.account == null) return;
  }
  await showDialog<void>(
    context: context,
    builder: (_) => _RemoteFavoritesDialog(app: app),
  );
}

class _RemoteFavoritesDialog extends StatefulWidget {
  const _RemoteFavoritesDialog({required this.app});
  final AppState app;
  @override
  State<_RemoteFavoritesDialog> createState() => _RemoteFavoritesState();
}

class _RemoteFavoritesState extends State<_RemoteFavoritesDialog> {
  CancelToken? token;
  List<FavoriteFolder> folders = const [];
  FavoriteFolder? folder;
  SourcePage<MediaEntry>? data;
  final Set<String> selected = {};
  bool busy = false;
  bool uncertain = false;
  bool writing = false;
  FavoriteSnapshot? reviewed;
  String? error;
  String? notice;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    initialize();
  }

  Future<void> initialize() async {
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    token = CancelToken();
    final account = widget.app.account;
    final epoch = widget.app.accountGeneration;
    try {
      if (account == null) {
        throw const SourceException('authentication', '请先登录 B站账号');
      }
      final result = await widget.app.source.favoriteFolders(
        account.id,
        cancelToken: token,
      );
      if (!mounted || epoch != widget.app.accountGeneration) return;
      setState(() {
        folders = result;
        folder = result.firstOrNull;
      });
      if (folder != null) await load();
    } catch (failure) {
      if (mounted) setState(() => error = readableError(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> load({int page = 1}) async {
    if (folder == null) return;
    token?.cancel();
    final request = token = CancelToken();
    final current = ++generation;
    final epoch = widget.app.accountGeneration;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final result = await widget.app.source.favoriteVideos(
        folder!.id,
        page: page,
        cancelToken: request,
      );
      if (mounted &&
          current == generation &&
          epoch == widget.app.accountGeneration) {
        setState(() {
          data = result;
          selected.clear();
          uncertain = widget.app.library.pendingFavoriteWrites().isNotEmpty;
          reviewed = null;
        });
      }
    } catch (failure) {
      if (mounted && current == generation) {
        setState(() => error = readableError(failure));
      }
    } finally {
      if (mounted && current == generation) setState(() => busy = false);
    }
  }

  Future<void> reviewComplete() async {
    if (folder == null) return;
    token?.cancel();
    final request = token = CancelToken();
    final current = ++generation, epoch = widget.app.accountGeneration;
    final selectedFolder = folder!;
    final account = widget.app.account;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final verified = await widget.app.source.account(cancelToken: request);
      if (account == null || verified?.id != account.id) {
        throw const SourceException('authentication', '登录已失效，请重新登录后核对');
      }
      final snapshot = await widget.app.source.favoriteSnapshot(
        selectedFolder.id,
        accountId: account.id,
        maxResources: 5000,
        cancelToken: request,
      );
      if (!mounted ||
          current != generation ||
          epoch != widget.app.accountGeneration) {
        return;
      }
      setState(() {
        reviewed = snapshot;
        if (!snapshot.complete) error = '收藏夹尚未完整读取，请重试；未执行任何写入';
      });
    } catch (failure) {
      if (mounted && current == generation) {
        setState(() => error = readableError(failure));
      }
    } finally {
      if (mounted && current == generation) setState(() => busy = false);
    }
  }

  Future<void> reconcile() async {
    setState(() {
      busy = true;
      error = null;
      notice = null;
      writing = true;
    });
    try {
      final results = await widget.app.favoriteSync.reconcileFavoriteWrites();
      if (!mounted) return;
      final message = results.map((result) => result.message).join('\n');
      final allReady = results.every((result) => result.state == 'ready');
      setState(() {
        uncertain = widget.app.library.pendingFavoriteWrites().isNotEmpty;
        if (allReady && !uncertain) {
          error = null;
          notice = message.isEmpty ? null : message;
        } else {
          notice = null;
          error = message.isEmpty ? null : message;
        }
      });
    } catch (failure) {
      if (mounted) setState(() => error = readableError(failure));
    } finally {
      writing = false;
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> importLocal({required bool favorite}) async {
    final target = favorite ? null : await choosePlaylist(context, widget.app);
    if (!favorite && target == null || !mounted) return;
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    try {
      final entries = <MediaEntry>[];
      for (final entry in data!.items.where(
        (item) => selected.contains(item.ref.bvid),
      )) {
        entries.add(await widget.app.metadata(entry.ref, cancelToken: token));
      }
      widget.app.library.addSources(
        entries,
        favorite: favorite,
        playlistId: target,
        duplicatePolicy: 'skip',
      );
      widget.app.changed();
      if (mounted) {
        setState(() => notice = '已导入 ${entries.length} 首，歌单中重复歌曲已跳过');
      }
    } catch (failure) {
      if (mounted) setState(() => error = readableError(failure));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> writeRemote({required bool remove}) async {
    FavoriteFolder? target;
    if (!remove) {
      target = await showMusicSheetOrDialog<FavoriteFolder>(
        context,
        (_) => DesktopChoiceDialog(
          title: '添加到 B站收藏夹',
          emptyLabel: '没有其他可选的收藏夹',
          options: [
            for (final item in folders)
              if (item.id != folder?.id)
                DesktopChoiceOption(
                  value: item,
                  label:
                      '${item.title} · FID ${item.id} · ${item.private ? '私密' : '公开'}',
                ),
          ],
        ),
        returnFocus: true,
        blur: false,
      );
      if (target == null) return;
    }
    if (!mounted ||
        data == null ||
        remove && folder == null ||
        !remove && target == null) {
      return;
    }
    final entries = data!.items
        .where((item) => selected.contains(item.ref.bvid))
        .toList();
    setState(() {
      busy = true;
      error = null;
      notice = null;
    });
    writing = true;
    try {
      final preview = await widget.app.favoriteSync.previewFavoriteWrite(
        remove ? folder! : target!,
        entries,
        add: !remove,
      );
      if (!mounted) return;
      final plan = preview.plan, operations = preview.operations;
      if (operations.isEmpty) {
        setState(() => notice = '所选视频已处于目标状态，无需远端写入');
        return;
      }
      setState(() => busy = false);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => MusicDialog(
          title: remove ? '预览从 B站移除' : '预览添加到 B站',
          width: 700,
          height: 580,
          body: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('账号 UID ${plan['accountId']}'),
                const SizedBox(height: 8),
                Text(
                  '收藏夹「${plan['folderTitle']}」 · FID ${plan['folderId']} · ${plan['private'] == true ? '私密' : '公开'}',
                ),
                const SizedBox(height: 8),
                Text(
                  '已完整读取 ${(plan['remoteBefore'] as List).length} 个资源；本次${remove ? '移除' : '添加'} ${operations.length} 个视频，${plan['unchanged']} 个已处于目标状态。',
                ),
                const SizedBox(height: 16),
                ...operations.map(
                  (op) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                      '${op['title']}\n${op['bvid']} · AV ${op['aid']}',
                    ),
                  ),
                ),
                const Text(
                  '仅变更上述远端视频。本地收藏、歌单成员、确切分 P、队列和歌词保留。确认后再核对实际结果；不会自动重试写入。',
                ),
              ],
            ),
          ),
          footer: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('取消'),
              ),
              const SizedBox(width: 12),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(
                  '确认${remove ? '移除' : '添加'} ${operations.length} 个视频',
                ),
              ),
            ],
          ),
        ),
      );
      if (confirmed != true || !mounted) return;
      setState(() => busy = true);
      final result = await widget.app.favoriteSync.commitFavoriteWrite(preview);
      if (!mounted) return;
      if (result.state != 'unknown') await load(page: data!.page);
      if (mounted) {
        setState(() {
          uncertain = widget.app.library.pendingFavoriteWrites().isNotEmpty;
          if (result.state == 'ready' && !uncertain) {
            error = null;
            notice = result.message;
          } else {
            notice = null;
            error = result.message;
          }
          if (!uncertain) selected.clear();
          reviewed = null;
        });
      }
    } catch (failure) {
      if (mounted) {
        setState(() {
          uncertain = widget.app.library.pendingFavoriteWrites().isNotEmpty;
          error = readableError(failure);
        });
      }
    } finally {
      writing = false;
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    token?.cancel();
    if (writing) widget.app.favoriteSync.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final compact = isCompactScreen(context);
    final theme = Theme.of(context);
    return MusicDialog(
      title: 'B站收藏夹',
      width: 900,
      height: 740,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: compact
                    ? MobilePickerButton<String?>(
                        key: ValueKey(folder?.id),
                        title: '选择 B站收藏夹',
                        value: folder?.id,
                        expand: true,
                        enabled: !busy && folders.isNotEmpty,
                        placeholder: '请选择收藏夹',
                        options: [
                          for (final item in folders)
                            (
                              value: item.id,
                              label: '${item.title} · ${item.count} 个视频',
                              subtitle:
                                  '${item.private ? '私密' : '公开'} · FID ${item.id}',
                            ),
                        ],
                        onSelected: (id) {
                          if (id == null) return;
                          folder = folders.firstWhere((item) => item.id == id);
                          data = null;
                          reviewed = null;
                          load();
                        },
                      )
                    : DesktopDropdownFormField<String>(
                        key: ValueKey(folder?.id),
                        initialValue: folder?.id,
                        decoration: const InputDecoration(labelText: '收藏夹'),
                        items: folders
                            .map(
                              (item) => DropdownMenuItem(
                                value: item.id,
                                child: Text(
                                  '${item.title} · ${item.count} 个视频 · FID ${item.id}',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: busy
                            ? null
                            : (id) {
                                folder = folders.firstWhere(
                                  (item) => item.id == id,
                                );
                                data = null;
                                reviewed = null;
                                load();
                              },
                      ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: '重新读取收藏夹',
                style: compact ? mobileCircleIconStyle(context) : null,
                onPressed: busy ? null : load,
                icon: const Icon(PhosphorIconsRegular.arrowClockwise, size: 18),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (compact) ...[
            if (widget.app.account != null || folder != null)
              Text(
                [
                  if (widget.app.account != null) widget.app.account!.name,
                  if (folder != null) folder!.private ? '私密收藏夹' : '公开收藏夹',
                ].join(' · '),
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            if (widget.app.account != null || folder != null)
              Text(
                [
                  if (widget.app.account != null)
                    'UID ${widget.app.account!.id}',
                  if (folder != null) 'FID ${folder!.id}',
                ].join(' · '),
                style: theme.textTheme.bodySmall,
              ),
          ] else ...[
            if (widget.app.account != null)
              Text(
                '账号 ${widget.app.account!.name} · UID ${widget.app.account!.id}',
              ),
            if (folder != null)
              Text(
                '当前账号自建收藏夹 · FID ${folder!.id} · ${folder!.private ? '私密' : '公开'}',
              ),
          ],
          TextButton(
            onPressed: busy ? null : reviewComplete,
            child: const Text('只读核对完整收藏夹'),
          ),
          if (reviewed != null)
            Text(
              '已读取 ${reviewed!.resources.length}/${reviewed!.total} 个资源 · ${reviewed!.complete ? '完整分页已核对' : '尚未完整'} · ${reviewed!.resources.where((entry) => !entry.available).length} 个不可用',
            ),
          if (widget.app.library.pendingFavoriteWrites().isNotEmpty)
            TextButton(
              onPressed: busy ? null : reconcile,
              child: const Text('只读核对上次写入'),
            ),
          Text(
            '先勾选本页视频再执行操作。导入保存每个视频的第一 P，其他分 P 可在歌曲资料中添加。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          ResourceNotice(
            busy: busy,
            error: error,
            message: notice,
            retry: busy ? null : load,
          ),
          Row(
            children: [
              TextButton(
                onPressed: busy || data == null
                    ? null
                    : () => setState(() {
                        if (selected.length == data!.items.length) {
                          selected.clear();
                        } else {
                          selected.addAll(
                            data!.items.map((entry) => entry.ref.bvid),
                          );
                        }
                      }),
                child: const Text('全选 / 取消'),
              ),
              const Spacer(),
              Text('已选 ${selected.length} 个'),
            ],
          ),
          Expanded(
            child: data == null || data!.items.isEmpty
                ? const EmptyMessage(
                    '暂无可显示的视频',
                    icon: PhosphorIconsRegular.folder,
                  )
                : ListView.builder(
                    itemCount: data!.items.length,
                    itemBuilder: (context, index) {
                      final entry = data!.items[index];
                      return Row(
                        children: [
                          Checkbox(
                            value: selected.contains(entry.ref.bvid),
                            onChanged: busy
                                ? null
                                : (value) => setState(() {
                                    if (value == true) {
                                      selected.add(entry.ref.bvid);
                                    } else {
                                      selected.remove(entry.ref.bvid);
                                    }
                                  }),
                          ),
                          Expanded(
                            child: TrackRow(
                              title: entry.title,
                              subtitle: entry.uploader ?? '',
                              artwork: entry.artwork,
                              onPlay: busy
                                  ? null
                                  : () => MusicActions(
                                      context,
                                      widget.app,
                                    ).playSource(entry),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
          if (data != null)
            PagePagination(
              page: data!.page,
              total: data!.total,
              pageSize: data!.pageSize,
              busy: busy,
              onPage: (page) => load(page: page),
            ),
        ],
      ),
      footer: Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 8,
        children: [
          TextButton(
            onPressed: busy || selected.isEmpty || uncertain
                ? null
                : () => writeRemote(remove: true),
            child: const Text('从 B站移除'),
          ),
          DialogTriggerButton(
            onPressed: busy || selected.isEmpty || uncertain
                ? null
                : () => writeRemote(remove: false),
            child: const Text('添加到其他收藏夹'),
          ),
          OutlinedButton(
            onPressed: busy || selected.isEmpty
                ? null
                : () => importLocal(favorite: true),
            child: const Text('导入到我的收藏'),
          ),
          DialogTriggerButton(
            variant: DialogTriggerStyle.filled,
            onPressed: busy || selected.isEmpty
                ? null
                : () => importLocal(favorite: false),
            child: const Text('导入到歌单'),
          ),
        ],
      ),
    );
  }
}
