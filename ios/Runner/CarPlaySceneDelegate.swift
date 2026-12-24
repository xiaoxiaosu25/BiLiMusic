import CarPlay
import UIKit

@objc final class CarPlaySceneDelegate: UIResponder,
  CPTemplateApplicationSceneDelegate,
  CPNowPlayingTemplateObserver,
  CarPlayBridgeObserver
{
  private var interfaceController: CPInterfaceController?
  private var tabBarTemplate: CPTabBarTemplate?

  private var favoritesTemplate: CPListTemplate?
  private var playlistsTemplate: CPListTemplate?
  private var songsTemplate: CPListTemplate?
  private var queueTemplate: CPListTemplate?

  private var activePlaylistId: String?
  private weak var activePlaylistTemplate: CPListTemplate?
  private weak var upNextTemplate: CPListTemplate?

  // MARK: - CPTemplateApplicationSceneDelegate

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didConnect interfaceController: CPInterfaceController
  ) {
    self.interfaceController = interfaceController

    // Boot or reuse the single shared FlutterEngine even when CarPlay launches
    // BiLiMusic while the iPhone screen is locked.
    _ = AppEngineHost.shared.ensureEngine()
    CarPlayBridge.shared.observer = self

    configureNowPlayingTemplate()
    let root = buildRootTabBar()
    tabBarTemplate = root
    interfaceController.setRootTemplate(root, animated: false, completion: nil)

    if CarPlayBridge.shared.isDartReady {
      onConnectedAndReady()
    }
  }

  func templateApplicationScene(
    _ templateApplicationScene: CPTemplateApplicationScene,
    didDisconnectInterfaceController interfaceController: CPInterfaceController
  ) {
    CPNowPlayingTemplate.shared.remove(self)
    if CarPlayBridge.shared.observer === self {
      CarPlayBridge.shared.observer = nil
    }
    CarPlayBridge.shared.notifySceneDisconnected()

    self.interfaceController = nil
    tabBarTemplate = nil
    favoritesTemplate = nil
    playlistsTemplate = nil
    songsTemplate = nil
    queueTemplate = nil
    activePlaylistId = nil
    activePlaylistTemplate = nil
    upNextTemplate = nil
  }

  // MARK: - CarPlayBridgeObserver

  func carPlayBridgeDidBecomeReady(state: CarPlayNowPlayingState) {
    updateNowPlayingButtons(state)
    onConnectedAndReady()
  }

  func carPlayBridgeDidRequestLibraryRefresh() {
    refreshFavorites()
    refreshPlaylists()
    refreshSongs()
    if let playlistId = activePlaylistId, let template = activePlaylistTemplate {
      refreshPlaylistDetail(playlistId: playlistId, template: template)
    }
  }

  func carPlayBridgeDidRequestQueueRefresh() {
    refreshQueue(into: queueTemplate)
    if let upNext = upNextTemplate {
      refreshQueue(into: upNext)
    }
  }

  func carPlayBridgeDidUpdateNowPlaying(_ state: CarPlayNowPlayingState) {
    updateNowPlayingButtons(state)
  }

  // MARK: - CPNowPlayingTemplateObserver

  func nowPlayingTemplateUpNextButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
    let list = CPListTemplate(
      title: "待播清单",
      sections: [loadingSection("正在读取待播清单…")]
    )
    list.emptyViewTitleVariants = ["待播清单为空"]
    list.emptyViewSubtitleVariants = ["在收藏、歌单或歌库中点选歌曲开始播放"]
    upNextTemplate = list
    interfaceController?.pushTemplate(list, animated: true, completion: nil)
    refreshQueue(into: list)
  }

  // MARK: - Root Tabs & Loading

  private func onConnectedAndReady() {
    CarPlayBridge.shared.notifySceneConnected { [weak self] state in
      guard let self else { return }
      if let state {
        self.updateNowPlayingButtons(state)
      }
      self.refreshAllTabs()
    }
  }

  private func buildRootTabBar() -> CPTabBarTemplate {
    let favorites = makeTabTemplate(
      title: "收藏",
      symbol: "heart.fill",
      emptyTitle: "暂无收藏歌曲",
      emptySubtitle: "在手机端收藏喜欢的歌曲后即可在此播放"
    )
    let playlists = makeTabTemplate(
      title: "歌单",
      symbol: "music.note.list",
      emptyTitle: "暂无歌单",
      emptySubtitle: "在手机端创建或同步 B 站歌单后即可在此浏览"
    )
    let songs = makeTabTemplate(
      title: "歌库",
      symbol: "music.note",
      emptyTitle: "歌库为空",
      emptySubtitle: "在手机端添加歌曲后即可在车载端快速播放"
    )
    let queue = makeTabTemplate(
      title: "待播",
      symbol: "list.bullet",
      emptyTitle: "当前没有待播曲目",
      emptySubtitle: "从收藏、歌单或歌库选择一首歌开始播放"
    )

    favoritesTemplate = favorites
    playlistsTemplate = playlists
    songsTemplate = songs
    queueTemplate = queue

    return CPTabBarTemplate(templates: [favorites, playlists, songs, queue])
  }

  private func makeTabTemplate(
    title: String,
    symbol: String,
    emptyTitle: String,
    emptySubtitle: String
  ) -> CPListTemplate {
    let template = CPListTemplate(
      title: title,
      sections: [loadingSection("正在加载 BiLiMusic…")]
    )
    template.tabTitle = title
    template.tabImage = UIImage(systemName: symbol)
    template.emptyViewTitleVariants = [emptyTitle]
    template.emptyViewSubtitleVariants = [emptySubtitle]
    return template
  }

  private func loadingSection(_ text: String) -> CPListSection {
    let item = CPListItem(text: text, detailText: nil)
    item.isEnabled = false
    return CPListSection(items: [item])
  }

  private func refreshAllTabs() {
    refreshFavorites()
    refreshPlaylists()
    refreshSongs()
    refreshQueue(into: queueTemplate)
    if let playlistId = activePlaylistId, let template = activePlaylistTemplate {
      refreshPlaylistDetail(playlistId: playlistId, template: template)
    }
  }

  private func maxTrackLimit(reserveQuickActions: Bool) -> Int {
    let cap = CPListTemplate.maximumItemCount
    let reserved = reserveQuickActions ? 2 : 0
    return max(1, min(100, cap - reserved))
  }

  // MARK: - Tab Refreshers

  private func refreshFavorites() {
    guard let template = favoritesTemplate else { return }
    let limit = maxTrackLimit(reserveQuickActions: true)
    CarPlayBridge.shared.fetchItems(tab: "favorites", limit: limit) { [weak self, weak template] items in
      guard let self, let template else { return }
      template.updateSections(
        self.buildTrackSections(items: items, tab: "favorites", containerId: nil, includeQuickActions: true)
      )
    }
  }

  private func refreshPlaylists() {
    guard let template = playlistsTemplate else { return }
    let limit = maxTrackLimit(reserveQuickActions: false)
    CarPlayBridge.shared.fetchItems(tab: "playlists", limit: limit) { [weak self, weak template] items in
      guard let self, let template else { return }
      if items.isEmpty {
        template.updateSections([])
        return
      }
      let listItems = items.map { self.makePlaylistListItem($0) }
      template.updateSections([CPListSection(items: listItems)])
    }
  }

  private func refreshPlaylistDetail(playlistId: String, template: CPListTemplate) {
    let limit = maxTrackLimit(reserveQuickActions: true)
    CarPlayBridge.shared.fetchItems(
      tab: "playlists",
      containerId: playlistId,
      limit: limit
    ) { [weak self, weak template] items in
      guard let self, let template else { return }
      template.updateSections(
        self.buildTrackSections(
          items: items,
          tab: "playlists",
          containerId: playlistId,
          includeQuickActions: true
        )
      )
    }
  }

  private func refreshSongs() {
    guard let template = songsTemplate else { return }
    let limit = maxTrackLimit(reserveQuickActions: true)
    CarPlayBridge.shared.fetchItems(tab: "songs", limit: limit) { [weak self, weak template] items in
      guard let self, let template else { return }
      template.updateSections(
        self.buildTrackSections(items: items, tab: "songs", containerId: nil, includeQuickActions: true)
      )
    }
  }

  private func refreshQueue(into template: CPListTemplate?) {
    guard let template else { return }
    let limit = maxTrackLimit(reserveQuickActions: false)
    CarPlayBridge.shared.fetchItems(tab: "queue", limit: limit) { [weak self, weak template] items in
      guard let self, let template else { return }
      if items.isEmpty {
        template.updateSections([])
        return
      }
      let listItems = items.map { self.makeQueueListItem($0) }
      template.updateSections([CPListSection(items: listItems)])
    }
  }

  // MARK: - Section & Item Builders

  private func buildTrackSections(
    items: [CarPlayBrowseItem],
    tab: String,
    containerId: String?,
    includeQuickActions: Bool
  ) -> [CPListSection] {
    if items.isEmpty { return [] }
    var sections: [CPListSection] = []
    if includeQuickActions && CPListTemplate.maximumSectionCount >= 2 {
      let playAll = CPListItem(
        text: "全部播放",
        detailText: "共 \(items.count) 首",
        image: UIImage(systemName: "play.fill")
      )
      playAll.handler = { [weak self] _, completion in
        self?.triggerPlay(
          tab: tab,
          containerId: containerId,
          itemId: nil,
          index: 0,
          shuffle: false,
          completion: completion
        )
      }

      let shuffleAll = CPListItem(
        text: "随机播放",
        detailText: nil,
        image: UIImage(systemName: "shuffle")
      )
      shuffleAll.handler = { [weak self] _, completion in
        self?.triggerPlay(
          tab: tab,
          containerId: containerId,
          itemId: nil,
          index: nil,
          shuffle: true,
          completion: completion
        )
      }
      sections.append(CPListSection(items: [playAll, shuffleAll]))
    }

    let trackItems = items.map { makeTrackListItem($0, tab: tab, containerId: containerId) }
    sections.append(CPListSection(items: trackItems, header: "歌曲", sectionIndexTitle: nil))
    return sections
  }

  private func makePlaylistListItem(_ model: CarPlayBrowseItem) -> CPListItem {
    let placeholder = UIImage(systemName: "music.note.list")
    let item = CPListItem(text: model.title, detailText: model.subtitle, image: placeholder)
    item.accessoryType = .disclosureIndicator
    attachArtwork(for: model, to: item)
    item.handler = { [weak self] _, completion in
      defer { completion() }
      self?.openPlaylist(model)
    }
    return item
  }

  private func makeTrackListItem(
    _ model: CarPlayBrowseItem,
    tab: String,
    containerId: String?
  ) -> CPListItem {
    let placeholder = UIImage(systemName: "music.note")
    let item = CPListItem(text: model.title, detailText: model.subtitle, image: placeholder)
    item.isPlaying = model.isPlaying
    attachArtwork(for: model, to: item)
    item.handler = { [weak self] _, completion in
      self?.triggerPlay(
        tab: tab,
        containerId: containerId,
        itemId: model.id,
        index: model.index,
        shuffle: false,
        completion: completion
      )
    }
    return item
  }

  private func makeQueueListItem(_ model: CarPlayBrowseItem) -> CPListItem {
    let placeholder = UIImage(systemName: "music.note")
    let item = CPListItem(text: model.title, detailText: model.subtitle, image: placeholder)
    item.isPlaying = model.isPlaying
    attachArtwork(for: model, to: item)
    item.handler = { [weak self] _, completion in
      self?.triggerPlay(
        tab: "queue",
        containerId: nil,
        itemId: model.id,
        index: model.index,
        shuffle: false,
        completion: completion
      )
    }
    return item
  }

  private func attachArtwork(for model: CarPlayBrowseItem, to item: CPListItem) {
    guard model.artworkFile != nil || model.artworkUrl != nil else { return }
    CarPlayBridge.shared.loadArtwork(
      url: model.artworkUrl,
      localPath: model.artworkFile,
      headers: model.artworkHeaders
    ) { [weak item] image in
      guard let item, let image else { return }
      item.setImage(image)
    }
  }

  private func openPlaylist(_ playlist: CarPlayBrowseItem) {
    let detail = CPListTemplate(
      title: playlist.title,
      sections: [loadingSection("正在加载歌单…")]
    )
    detail.emptyViewTitleVariants = ["该歌单暂无可播放曲目"]
    activePlaylistId = playlist.id
    activePlaylistTemplate = detail
    interfaceController?.pushTemplate(detail, animated: true, completion: nil)
    refreshPlaylistDetail(playlistId: playlist.id, template: detail)
  }

  private func triggerPlay(
    tab: String,
    containerId: String?,
    itemId: String?,
    index: Int?,
    shuffle: Bool,
    completion: @escaping () -> Void
  ) {
    CarPlayBridge.shared.play(
      tab: tab,
      containerId: containerId,
      itemId: itemId,
      index: index,
      shuffle: shuffle
    ) { [weak self] ok, _ in
      completion()
      if ok {
        self?.showNowPlaying()
      } else if tab == "queue" {
        self?.carPlayBridgeDidRequestQueueRefresh()
      } else {
        self?.carPlayBridgeDidRequestLibraryRefresh()
      }
    }
  }

  // MARK: - Now Playing

  private func configureNowPlayingTemplate() {
    let nowPlaying = CPNowPlayingTemplate.shared
    nowPlaying.add(self)
    nowPlaying.isUpNextButtonEnabled = true
    nowPlaying.upNextTitle = "待播清单"
    nowPlaying.isAlbumArtistButtonEnabled = false
    updateNowPlayingButtons(.empty)
  }

  private func updateNowPlayingButtons(_ state: CarPlayNowPlayingState) {
    let nowPlaying = CPNowPlayingTemplate.shared
    nowPlaying.isUpNextButtonEnabled = state.queueCount > 0

    var buttons: [CPNowPlayingButton] = []

    if state.canFavorite,
      let heartImage = UIImage(systemName: state.isFavorite ? "heart.fill" : "heart")
    {
      let favoriteButton = CPNowPlayingImageButton(image: heartImage) { [weak self] _ in
        CarPlayBridge.shared.toggleFavorite { updated in
          if let updated {
            self?.updateNowPlayingButtons(updated)
          }
        }
      }
      favoriteButton.isSelected = state.isFavorite
      buttons.append(favoriteButton)
    }

    let modeSymbol: String
    let modeSelected: Bool
    switch state.playMode {
    case "listLoop":
      modeSymbol = "repeat"
      modeSelected = true
    case "singleLoop":
      modeSymbol = "repeat.1"
      modeSelected = true
    case "shuffle":
      modeSymbol = "shuffle"
      modeSelected = true
    default:
      modeSymbol = "list.number"
      modeSelected = false
    }
    if let modeImage = UIImage(systemName: modeSymbol) {
      let modeButton = CPNowPlayingImageButton(image: modeImage) { [weak self] _ in
        CarPlayBridge.shared.cyclePlayMode { updated in
          if let updated {
            self?.updateNowPlayingButtons(updated)
          }
        }
      }
      modeButton.isSelected = modeSelected
      buttons.append(modeButton)
    }

    nowPlaying.updateNowPlayingButtons(buttons)
  }

  private func showNowPlaying() {
    guard let controller = interfaceController else { return }
    let nowPlaying = CPNowPlayingTemplate.shared
    if controller.topTemplate === nowPlaying {
      return
    }
    if controller.templates.contains(where: { $0 === nowPlaying }) {
      controller.pop(to: nowPlaying, animated: true, completion: nil)
      return
    }
    controller.pushTemplate(nowPlaying, animated: true, completion: nil)
  }
}
