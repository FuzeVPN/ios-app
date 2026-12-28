import Flutter
import UIKit
import WebKit

private extension BridgeReply {
    func challengeFailure(_ code: String) {
        success(FlutterError(code: code, message: nil, details: nil))
    }
}

@MainActor
final class SecurityChallengeBridge {
    private let channel: FlutterMethodChannel
    private let messenger: FlutterBinaryMessenger
    private var current: TurnstileController?
    private var rules: WKContentRuleList?

    init(messenger: FlutterBinaryMessenger) {
        self.messenger = messenger
        channel = FlutterMethodChannel(name: "com.fuzevpn/security_challenge", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            let reply = BridgeReply(result)
            guard let self else { return reply.challengeFailure("unavailable") }
            self.handle(call, reply: reply)
        }
    }

    private func handle(_ call: FlutterMethodCall, reply: BridgeReply) {
        guard call.method == "solve" || call.method == "cancel" else {
            return reply.success(FlutterMethodNotImplemented)
        }
        guard let fields = call.arguments as? [String: String]
        else { return reply.challengeFailure("invalid_request") }
        if call.method == "cancel" {
            guard fields.count == 1, let id = fields["requestId"], TurnstilePolicy.validID(id)
            else { return reply.challengeFailure("invalid_request") }
            if let current, current.requestID == id { current.cancel() }
            return reply.success(nil)
        }
        guard let request = TurnstilePolicy.SolveRequest(fields)
        else { return reply.challengeFailure("invalid_request") }
        guard current == nil else { return reply.challengeFailure("busy") }
        guard let window = AuthPresentation.window(for: messenger),
              let presenter = window.rootViewController, presenter.presentedViewController == nil,
              presenter.viewIfLoaded?.window === window, !presenter.isBeingDismissed
        else { return reply.challengeFailure("interrupted") }
        let controller = TurnstileController(request: request)
        current = controller
        controller.onFinish = { [weak self, weak controller] outcome in
            guard let self, let controller, self.current === controller else { return }
            self.current = nil
            controller.stop()
            switch outcome {
            case .success(let token):
                reply.success(["requestId": controller.requestID, "token": token])
            case .failure(let error):
                reply.challengeFailure(error.code)
            }
        }
        controller.observeLifecycle(of: window)
        presenter.present(controller, animated: true) { [weak self, weak controller] in
            guard let controller else { return }
            guard let self, self.current === controller else {
                controller.stop()
                return
            }
            self.load(controller)
        }
    }

    private func load(_ controller: TurnstileController) {
        if let rules { return controller.loadChallenge(rules: rules) }
        let store: WKContentRuleListStore? = WKContentRuleListStore.default()
        guard let store else { return controller.unavailable() }
        store.compileContentRuleList(
            forIdentifier: "com.fuzevpn.ios.turnstile",
            encodedContentRuleList: TurnstilePolicy.rules
        ) { [weak self, weak controller] list, _ in
            DispatchQueue.main.async {
                guard let self, let controller, self.current === controller else { return }
                guard let list else { return controller.unavailable() }
                self.rules = list
                controller.loadChallenge(rules: list)
            }
        }
    }
}

private final class TurnstileController: UIViewController, WKNavigationDelegate, WKUIDelegate {
    let requestID: String
    var onFinish: ((Result<String, BridgeError>) -> Void)?
    private let action: TurnstilePolicy.Action
    private let cancelLabel: String
    private let deadline = DispatchTime.now() + .milliseconds(TurnstilePolicy.timeoutMilliseconds)
    private let content = UIView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var challenge: WKWebView?
    private var initialNavigation = true
    private var committed = false
    private var ready = false

    init(request: TurnstilePolicy.SolveRequest) {
        requestID = request.id
        action = request.action
        cancelLabel = request.cancelLabel
        super.init(nibName: nil, bundle: nil)
        title = request.title
        modalPresentationStyle = .formSheet
        preferredContentSize = CGSize(width: 420, height: 440)
        isModalInPresentation = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let heading = UILabel()
        heading.text = title
        heading.font = .preferredFont(forTextStyle: .headline)
        heading.numberOfLines = 0
        heading.textAlignment = .center
        heading.accessibilityTraits.insert(.header)
        let button = UIButton(type: .system)
        button.setTitle(cancelLabel, for: .normal)
        button.titleLabel?.numberOfLines = 0
        button.addTarget(self, action: #selector(cancel), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [heading, content, button])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        content.addSubview(spinner)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.startAnimating()
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: safe.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -16),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            spinner.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
    }

    func observeLifecycle(of window: UIWindow) {
        for name in [UIScene.didEnterBackgroundNotification, UIScene.didDisconnectNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(sceneUnavailable(_:)), name: name, object: window.windowScene
            )
        }
        DispatchQueue.main.asyncAfter(deadline: deadline) { [weak self] in self?.expired() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil { cancel() }
    }

    func loadChallenge(rules: WKContentRuleList) {
        guard onFinish != nil, let origin = URL(string: TurnstilePolicy.origin),
              let html = try? TurnstileDocument.html(action: action) else { return unavailable() }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController.add(rules)
        let web = WKWebView(frame: content.bounds, configuration: configuration)
        web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsLinkPreview = false
        web.isOpaque = false
        web.backgroundColor = .clear
        challenge = web
        content.insertSubview(web, belowSubview: spinner)
        guard web.loadHTMLString(html, baseURL: origin) != nil else { return unavailable() }
    }

    @objc func cancel() { onFinish?(.failure(BridgeError("cancelled"))) }
    @objc private func sceneUnavailable(_ notification: Notification) { interrupted() }
    private func interrupted() { onFinish?(.failure(BridgeError("interrupted"))) }
    private func expired() { onFinish?(.failure(BridgeError("expired"))) }
    func unavailable() { onFinish?(.failure(BridgeError("unavailable"))) }
    private func invalid() { onFinish?(.failure(BridgeError("invalid_response"))) }
    private func providerError() { onFinish?(.failure(BridgeError("provider_error"))) }

    // Invalidate ownership before teardown. Stop callbacks cannot deliver a second outcome.
    func stop() {
        onFinish = nil
        NotificationCenter.default.removeObserver(self)
        challenge?.navigationDelegate = nil
        challenge?.uiDelegate = nil
        challenge?.stopLoading()
        challenge?.removeFromSuperview()
        challenge = nil
        if presentingViewController != nil && !isBeingPresented && !isBeingDismissed {
            dismiss(animated: false)
        }
    }

    private func poll() {
        guard onFinish != nil, let web = challenge else { return }
        guard DispatchTime.now() < deadline else { return expired() }
        guard web.window != nil else { return interrupted() }
        guard committed, web.url?.absoluteString == TurnstilePolicy.origin else { return invalid() }
        web.evaluateJavaScript(TurnstileDocument.takeResultScript) { [weak self] raw, error in
            guard let self, self.onFinish != nil else { return }
            guard DispatchTime.now() < self.deadline else { return self.expired() }
            guard error == nil else { return self.unavailable() }
            guard self.challenge?.url?.absoluteString == TurnstilePolicy.origin else { return self.invalid() }
            do {
                switch try TurnstilePolicy.parse(raw) {
                case .pending:
                    break
                case .ready:
                    self.ready = true
                    self.spinner.stopAnimating()
                case .failed:
                    return self.providerError()
                case .expired:
                    return self.expired()
                case .token(let token):
                    self.onFinish?(.success(token))
                    return
                }
            } catch {
                return self.invalid()
            }
            self.schedulePoll()
        }
    }

    private func schedulePoll() {
        DispatchQueue.main.asyncAfter(
            deadline: .now() + .milliseconds(TurnstilePolicy.pollMilliseconds)
        ) { [weak self] in self?.poll() }
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard let frame = navigationAction.targetFrame, let url = navigationAction.request.url,
              !navigationAction.shouldPerformDownload, onFinish != nil else { return .cancel }
        if frame.isMainFrame {
            let initial = initialNavigation && !committed && url.absoluteString == TurnstilePolicy.origin
            initialNavigation = false
            if !initial { DispatchQueue.main.async { [weak self] in self?.invalid() } }
            return initial ? .allow : .cancel
        }
        return TurnstilePolicy.allowsFrame(url) ? .allow : .cancel
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        guard onFinish != nil, navigationResponse.canShowMIMEType,
              let url = navigationResponse.response.url else { return .cancel }
        let allowed = navigationResponse.isForMainFrame
            ? !committed && url.absoluteString == TurnstilePolicy.origin
            : TurnstilePolicy.allowsFrame(url)
        return allowed ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard !committed, webView.url?.absoluteString == TurnstilePolicy.origin else { return invalid() }
        committed = true
        DispatchQueue.main.asyncAfter(
            deadline: .now() + .milliseconds(TurnstilePolicy.startupMilliseconds)
        ) { [weak self] in
            guard let self, !self.ready else { return }
            self.providerError()
        }
        schedulePoll()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        unavailable()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        unavailable()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { unavailable() }

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? { nil }

    func webView(
        _ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        .deny
    }
}
