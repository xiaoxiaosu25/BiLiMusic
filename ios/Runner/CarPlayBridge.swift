import Flutter
import UIKit

struct CarPlayBrowseItem {
  let id: String
  let title: String
  let subtitle: String
  let kind: String
  let containerId: String?
  let artworkUrl: String?
  let artworkFile: String?
  let artworkHeaders: [String: String]
  let isPlaying: Bool
  let itemCount: Int?
  let index: Int?

  init?(dictionary: [String: Any]) {
    guard
      let id = dictionary["id"] as? String,
      let title = dictionary["title"] as? String
    else {
      return nil
    }
    self.id = id
    self.title = title
    self.subtitle = dictionary["subtitle"] as? String ?? ""
    self.kind = dictionary["kind"] as? String ?? "track"
    self.containerId = dictionary["containerId"] as? String
    self.artworkUrl = dictionary["artworkUrl"] as? String
    self.artworkFile = dictionary["artworkFile"] as? String
    self.artworkHeaders = dictionary["artworkHeaders"] as? [String: String] ?? [:]
    self.isPlaying = dictionary["isPlaying"] as? Bool ?? false
    self.itemCount = dictionary["itemCount"] as? Int
    self.index = dictionary["index"] as? Int
  }
}

struct CarPlayNowPlayingState {
  let hasItem: Bool
  let isPlaying: Bool
  let isFavorite: Bool
  let canFavorite: Bool
  let playMode: String
  let queueCount: Int

  static let empty = CarPlayNowPlayingState(
    hasItem: false,
    isPlaying: false,
    isFavorite: false,
    canFavorite: false,
    playMode: "sequence",
    queueCount: 0
  )

  init(
    hasItem: Bool,
    isPlaying: Bool,
    isFavorite: Bool,
    canFavorite: Bool,
    playMode: String,
    queueCount: Int
  ) {
    self.hasItem = hasItem
    self.isPlaying = isPlaying
    self.isFavorite = isFavorite
    self.canFavorite = canFavorite
    self.playMode = playMode
    self.queueCount = queueCount
  }

  init(dictionary: [String: Any]) {
    self.hasItem = dictionary["hasItem"] as? Bool ?? false
    self.isPlaying = dictionary["isPlaying"] as? Bool ?? false
    self.isFavorite = dictionary["isFavorite"] as? Bool ?? false
    self.canFavorite = dictionary["canFavorite"] as? Bool ?? false
    self.playMode = dictionary["playMode"] as? String ?? "sequence"
    self.queueCount = dictionary["queueCount"] as? Int ?? 0
  }
}

protocol CarPlayBridgeObserver: AnyObject {
  func carPlayBridgeDidBecomeReady(state: CarPlayNowPlayingState)
  func carPlayBridgeDidRequestLibraryRefresh()
  func carPlayBridgeDidRequestQueueRefresh()
  func carPlayBridgeDidUpdateNowPlaying(_ state: CarPlayNowPlayingState)
}

final class CarPlayBridge {
  static let shared = CarPlayBridge()
  static let channelName = "bilimusic/carplay"

  weak var observer: CarPlayBridgeObserver?
  private(set) var isDartReady = false

  private var channel: FlutterMethodChannel?
  private var protectedDataObserver: NSObjectProtocol?
  private let artworkCache: NSCache<NSString, UIImage> = {
    let cache = NSCache<NSString, UIImage>()
    cache.countLimit = 80
    cache.totalCostLimit = 12 * 1024 * 1024
    return cache
  }()
  private let artworkSession: URLSession = {
    let config = URLSessionConfiguration.default
    config.timeoutIntervalForRequest = 12
    config.timeoutIntervalForResource = 20
    config.urlCache = URLCache(
      memoryCapacity: 8 * 1024 * 1024,
      diskCapacity: 32 * 1024 * 1024,
      diskPath: "bilimusic-carplay-artwork"
    )
    return URLSession(configuration: config)
  }()

  private init() {}

  func attach(messenger: FlutterBinaryMessenger) {
    let methodChannel = FlutterMethodChannel(
      name: Self.channelName,
      binaryMessenger: messenger
    )
    methodChannel.setMethodCallHandler { [weak self] call, result in
      self?.handleDartCall(call, result: result)
    }
    channel = methodChannel
    if protectedDataObserver == nil {
      protectedDataObserver = NotificationCenter.default.addObserver(
        forName: UIApplication.protectedDataDidBecomeAvailableNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        self?.notifyProtectedDataAvailable()
      }
    }
  }

  private func handleDartCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    DispatchQueue.main.async { [weak self] in
      guard let self else {
        result(nil)
        return
      }
      switch call.method {
      case "notifyReady":
        self.isDartReady = true
        let state = (call.arguments as? [String: Any]).map(CarPlayNowPlayingState.init) ?? .empty
        self.observer?.carPlayBridgeDidBecomeReady(state: state)
        result(true)
        if UIApplication.shared.isProtectedDataAvailable {
          self.notifyProtectedDataAvailable()
        }
      case "refreshLibrary":
        self.observer?.carPlayBridgeDidRequestLibraryRefresh()
        result(true)
      case "refreshQueue":
        self.observer?.carPlayBridgeDidRequestQueueRefresh()
        result(true)
      case "updateNowPlayingControls":
        if let dict = call.arguments as? [String: Any] {
          self.observer?.carPlayBridgeDidUpdateNowPlaying(CarPlayNowPlayingState(dictionary: dict))
        }
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func notifyProtectedDataAvailable() {
    if isDartReady {
      invoke("protectedDataAvailable", arguments: nil) { _ in }
    }
  }

  func notifySceneConnected(completion: @escaping (CarPlayNowPlayingState?) -> Void) {
    invoke("sceneConnected", arguments: nil) { raw in
      if let dict = raw as? [String: Any] {
        completion(CarPlayNowPlayingState(dictionary: dict))
      } else {
        completion(nil)
      }
    }
  }

  func notifySceneDisconnected() {
    invoke("sceneDisconnected", arguments: nil) { _ in }
  }

  func fetchItems(
    tab: String,
    containerId: String? = nil,
    limit: Int = 100,
    completion: @escaping ([CarPlayBrowseItem]) -> Void
  ) {
    var args: [String: Any] = ["tab": tab, "limit": limit]
    if let containerId {
      args["containerId"] = containerId
    }
    invoke("getItems", arguments: args) { raw in
      guard let list = raw as? [[String: Any]] else {
        completion([])
        return
      }
      completion(list.compactMap(CarPlayBrowseItem.init))
    }
  }

  func play(
    tab: String,
    containerId: String? = nil,
    itemId: String? = nil,
    index: Int? = nil,
    shuffle: Bool = false,
    completion: @escaping (Bool, String?) -> Void
  ) {
    var args: [String: Any] = ["tab": tab, "shuffle": shuffle]
    if let containerId { args["containerId"] = containerId }
    if let itemId { args["itemId"] = itemId }
    if let index { args["index"] = index }
    invoke("play", arguments: args) { raw in
      if let dict = raw as? [String: Any] {
        completion(dict["ok"] as? Bool ?? false, dict["error"] as? String)
      } else {
        completion(false, nil)
      }
    }
  }

  func fetchNowPlayingState(completion: @escaping (CarPlayNowPlayingState) -> Void) {
    invoke("getNowPlayingState", arguments: nil) { raw in
      if let dict = raw as? [String: Any] {
        completion(CarPlayNowPlayingState(dictionary: dict))
      } else {
        completion(.empty)
      }
    }
  }

  func toggleFavorite(completion: @escaping (CarPlayNowPlayingState?) -> Void) {
    invoke("toggleFavorite", arguments: nil) { raw in
      if let dict = raw as? [String: Any] {
        completion(CarPlayNowPlayingState(dictionary: dict))
      } else {
        completion(nil)
      }
    }
  }

  func cyclePlayMode(completion: @escaping (CarPlayNowPlayingState?) -> Void) {
    invoke("cyclePlayMode", arguments: nil) { raw in
      if let dict = raw as? [String: Any] {
        completion(CarPlayNowPlayingState(dictionary: dict))
      } else {
        completion(nil)
      }
    }
  }

  func loadArtwork(
    url: String?,
    localPath: String?,
    headers: [String: String],
    targetSize: CGSize = CGSize(width: 88, height: 88),
    completion: @escaping (UIImage?) -> Void
  ) {
    let cacheKey = (localPath ?? url ?? "") as NSString
    if cacheKey.length == 0 {
      completion(nil)
      return
    }
    if let cached = artworkCache.object(forKey: cacheKey) {
      completion(cached)
      return
    }

    if let localPath, !localPath.isEmpty {
      DispatchQueue.global(qos: .userInitiated).async { [weak self] in
        if let data = try? Data(contentsOf: URL(fileURLWithPath: localPath)),
          let decoded = self?.resizeImage(data: data, targetSize: targetSize)
        {
          self?.artworkCache.setObject(decoded, forKey: cacheKey, cost: Self.imageCost(decoded))
          DispatchQueue.main.async { completion(decoded) }
          return
        }
        self?.downloadArtwork(
          url: url,
          headers: headers,
          cacheKey: cacheKey,
          targetSize: targetSize,
          completion: completion
        )
      }
      return
    }

    downloadArtwork(
      url: url,
      headers: headers,
      cacheKey: cacheKey,
      targetSize: targetSize,
      completion: completion
    )
  }

  private func downloadArtwork(
    url: String?,
    headers: [String: String],
    cacheKey: NSString,
    targetSize: CGSize,
    completion: @escaping (UIImage?) -> Void
  ) {
    guard let urlString = url, let resolved = URL(string: urlString) else {
      DispatchQueue.main.async { completion(nil) }
      return
    }
    var request = URLRequest(url: resolved)
    for (name, value) in headers {
      request.setValue(value, forHTTPHeaderField: name)
    }
    artworkSession.dataTask(with: request) { [weak self] data, response, _ in
      guard
        let self,
        let http = response as? HTTPURLResponse,
        (200..<300).contains(http.statusCode),
        let data,
        let image = self.resizeImage(data: data, targetSize: targetSize)
      else {
        DispatchQueue.main.async { completion(nil) }
        return
      }
      self.artworkCache.setObject(image, forKey: cacheKey, cost: Self.imageCost(image))
      DispatchQueue.main.async { completion(image) }
    }.resume()
  }

  private func resizeImage(data: Data, targetSize: CGSize) -> UIImage? {
    guard let raw = UIImage(data: data) else { return nil }
    let format = UIGraphicsImageRendererFormat()
    // Use fixed 2x CarPlay scale so image rendering stays strictly off-main-thread safe.
    format.scale = 2.0
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
    return renderer.image { _ in
      let aspect = max(targetSize.width / max(raw.size.width, 1), targetSize.height / max(raw.size.height, 1))
      let drawWidth = raw.size.width * aspect
      let drawHeight = raw.size.height * aspect
      let drawRect = CGRect(
        x: (targetSize.width - drawWidth) / 2,
        y: (targetSize.height - drawHeight) / 2,
        width: drawWidth,
        height: drawHeight
      )
      raw.draw(in: drawRect)
    }
  }

  private static func imageCost(_ image: UIImage) -> Int {
    guard let cgImage = image.cgImage else { return 32 * 1024 }
    return cgImage.bytesPerRow * cgImage.height
  }

  private func invoke(
    _ method: String,
    arguments: Any?,
    completion: @escaping (Any?) -> Void
  ) {
    DispatchQueue.main.async { [weak self] in
      guard let channel = self?.channel else {
        completion(nil)
        return
      }
      channel.invokeMethod(method, arguments: arguments) { result in
        if result is FlutterError || (result as? NSObject) === FlutterMethodNotImplemented {
          completion(nil)
        } else {
          completion(result)
        }
      }
    }
  }
}
