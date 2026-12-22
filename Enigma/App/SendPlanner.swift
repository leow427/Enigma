import Foundation

/// Where a send goes, decided in one place from the mode, models and connection at that moment. The
/// window carries the answer out. Chat, screenshots and /compact all ask here, so they can't disagree.
struct SendPlanner {
  var mode: ChatMode
  var localModel: LocalModel?
  var provider: CloudProviderID
  /// As typed in Settings, so it may hold spaces.
  var modelID: String
  var isOffline = false
  var nativeToolsEnabled = false
  // Chat and /compact ask these only when the answer matters: checking a provider can reach the Keychain.
  var isCloudConfigured: () -> Bool = { false }
  /// The cloud Auto may use when this Mac's model isn't enough.
  var autoCloud: () -> AutoRouter.CloudConfiguration? = { nil }
  /// Set while every free model is out of usage (F34).
  var freeModelsOutNotice: () -> String? = { nil }
  var modelName: (String) -> String = { $0 }

  private var trimmedModelID: String { modelID.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var localRoute: Route? {
    localModel.map { Route(mode: .local, providerID: "local", modelID: $0.id, usesNetwork: false) }
  }

  /// Cloud with every free model out of usage answers on this Mac instead, and says so above the reply.
  private func answeringMode() -> (mode: ChatMode, notice: String?) {
    guard mode == .cloud, localModel != nil, let notice = freeModelsOutNotice() else { return (mode, nil) }
    return (.local, notice)
  }

  /// What Auto may route to right now.
  private func reachableAutoCloud() -> AutoRouter.CloudConfiguration? {
    AutoRouter.reachableCloud(autoCloud(), isOffline: isOffline, localModel: localModel)
  }

  // MARK: Chat

  enum Chat: Equatable {
    case native(Route)
    case local
    case cloud(CloudProviderID, modelID: String)
    case auto(AutoRouter.CloudConfiguration?)
  }

  func chat(prompt: String, searchEnabled: Bool) -> (send: Chat, notice: String?) {
    let (mode, notice) = answeringMode()
    if let route = nativeRoute(for: .chat(prompt: prompt, searchEnabled: searchEnabled), mode: mode) {
      return (.native(route), notice)
    }
    switch mode {
    case .local: return (.local, notice)
    case .cloud: return (.cloud(provider, modelID: modelID), notice)
    case .auto: return (.auto(reachableAutoCloud()), notice)
    }
  }

  /// The route a Messages send takes through `submitNative`, or nil for the older path.
  func messagesRoute(prompt: String) -> Route? { nativeRoute(for: .messages(prompt: prompt), mode: mode) }

  private func nativeRoute(for submission: ComposerSubmission, mode: ChatMode) -> Route? {
    ComposerSubmission.nativeRoute(for: submission, mode: mode, nativeToolsEnabled: nativeToolsEnabled, localModel: localModel,
                                   cloudProvider: provider, cloudModelID: modelID)
  }

  // MARK: /compact

  /// The model `/compact` summarizes with: the selected route; in Auto, this Mac's model, else Auto's cloud.
  func compactRoute() -> Route? {
    let (mode, _) = answeringMode()
    switch mode {
    case .local: return localRoute
    case .auto:
      return localRoute ?? reachableAutoCloud().map {
        Route(mode: .cloud, providerID: $0.provider.rawValue, modelID: $0.modelID, usesNetwork: true, isAuto: true)
      }
    case .cloud:
      return trimmedModelID.isEmpty ? nil
        : Route(mode: .cloud, providerID: provider.rawValue, modelID: trimmedModelID, usesNetwork: true)
    }
  }

  // MARK: Screenshots

  struct Screenshot {
    var prompt: String
    var searchEnabled = false
    var ocr: ScreenOCRResult
    var contextMessages: [ChatMessage] = []
    var summary: String?
    var allowsCloudScreenshots = false
    var hasExplainedCloudPermission = false
    /// Whether Auto may send this chat on a route, and whether it's the files it used that keep it here.
    var autoMayUse: (Route) -> Bool = { _ in true }
    var filesStay: (Route) -> Bool = { _ in false }
  }

  enum Screen: Equatable {
    case send(ScreenRoutingPolicy.Decision, mode: ChatMode, notice: String?)
    /// Nothing was decided, and why. The draft and screenshot stay.
    case refused(String)
  }

  func screen(_ screenshot: Screenshot) -> Screen {
    let automatic = mode == .auto ? AutoRouter.decide(AutoRouter.Request(
      selectedMode: .auto, webSearchEnabled: screenshot.searchEnabled, prompt: screenshot.prompt,
      contextMessages: screenshot.contextMessages, localModel: localModel,
      additionalInputTokens: ContextEstimate.tokens(screenshot.ocr.text) + 512
        + (ScreenRoutingPolicy.requiresVision(prompt: screenshot.prompt, ocr: screenshot.ocr) ? 4096 : 0),
      cloud: reachableAutoCloud(), summary: screenshot.summary)) : nil
    if let limitation = automatic?.limitation { return .refused(limitation.message) }
    // Auto keeps a chat that holds message text, or used files, on this Mac, as submitAuto does.
    let staysLocal = automatic?.route.map { !screenshot.autoMayUse($0) } ?? false
    let filesStay = automatic?.route.map(screenshot.filesStay) ?? false
    if staysLocal, localModel == nil {
      return .refused(filesStay ? AutoRouter.localFilesStayNotice : NativeToolsError.messageTextStays.localizedDescription)
    }
    func decide(_ mode: ChatMode, cloud: ScreenModel?) -> ScreenRoutingPolicy.Decision {
      ScreenRoutingPolicy.decide(ScreenRoutingPolicy.Request(
        prompt: screenshot.prompt, ocr: screenshot.ocr, mode: mode, localText: localModel?.screenModel, cloudText: cloud,
        autoRoute: staysLocal ? nil : automatic?.route, allowCloudScreenshots: screenshot.allowsCloudScreenshots,
        hasExplainedCloudPermission: screenshot.hasExplainedCloudPermission, isOffline: isOffline))
    }
    let (answering, outNotice) = answeringMode()
    if let outNotice {
      // Unless this Mac's model can't read the picture: then the cloud says what's wrong, as before.
      let local = decide(answering, cloud: nil)
      if local.model != nil { return .send(local, mode: answering, notice: outNotice) }
    }
    return .send(decide(mode, cloud: staysLocal ? nil : cloudModel(automatic?.route)), mode: mode,
                 notice: filesStay ? AutoRouter.localFilesStayNotice : nil)
  }

  /// Auto's cloud pick, not the Cloud-mode choice: for Free models they differ (F34).
  private func cloudModel(_ route: Route?) -> ScreenModel? {
    if let route, route.mode == .cloud, let provider = CloudProviderID(rawValue: route.providerID) {
      var model = CloudModel(id: route.modelID, displayName: modelName(route.modelID), provider: provider).screenModel
      model.isAuto = true
      return model
    }
    guard isCloudConfigured() else { return nil }
    return CloudModel(id: trimmedModelID, displayName: modelName(trimmedModelID), provider: provider).screenModel
  }
}
