import SwiftUI
import UIKit

// MARK: - Your bridge, made by Idle Pro (decided by Tommaso on 17 Dec, phase 2)
// The connector of the AI apps (Claude, ChatGPT, Gemini) reaches Idle Pro through a small bridge on Cloudflare
// (idle-bridge, a Worker with a Durable Object). Instead of copying a repository, the user makes a free Cloudflare
// account and an API token (template "Edit Cloudflare Workers"); Idle Pro uploads the code of the bridge
// (BridgeScript, the same as idle-bridge/src/index.js), turns on its workers.dev address and fills it in the
// connector. The same button updates the bridge when the app has a newer one.
// The token stays in the Keychain (only to update the bridge later; it can be removed). Only the user sets
// this up: the AI never touches its own connection (ConnectorView and this view are exceptions of the coverage).

@MainActor
final class BridgeDeployer: ObservableObject {
    static let shared = BridgeDeployer()

    enum Phase: Equatable {
        case idle
        case working(String)
        case askReplace          // a Worker called idle-bridge is already there
        case done(String)
        case failed(String)
    }

    @Published var phase: Phase = .idle
    @Published private(set) var hasToken: Bool
    @Published private(set) var log: [String] = []

    static let tokenAccount = "cloudflare.apiToken"
    static let scriptName = "idle-bridge"
    private let api = "https://api.cloudflare.com/client/v4"

    private init() {
        hasToken = Keychain.read(BridgeDeployer.tokenAccount) != nil
    }

    var working: Bool { if case .working = phase { return true } else { return false } }

    func setToken(_ t: String) {
        let s = t.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { Keychain.delete(BridgeDeployer.tokenAccount) } else { Keychain.write(s, BridgeDeployer.tokenAccount) }
        hasToken = !s.isEmpty
    }

    // The whole job: account → address (workers.dev) → code of the bridge → address on → the connector
    func deploy(replace: Bool) {
        guard !working else { return }
        guard let token = Keychain.read(BridgeDeployer.tokenAccount) else {
            phase = .failed("Paste your Cloudflare API token first.")
            return
        }
        log = []
        Task { await run(token: token, replace: replace) }
    }

    private func step(_ s: String) {
        phase = .working(s)
        log.append(s)
    }

    private func run(token: String, replace: Bool) async {
        do {
            step("Looking for your Cloudflare account…")
            let account = try await accountID(token)

            step("Checking your workers.dev address…")
            let sub = try await subdomain(token, account)

            if !replace {
                step("Looking for a bridge already there…")
                if try await scriptExists(token, account) {
                    phase = .askReplace
                    return
                }
            }

            step("Uploading the bridge (version \(BridgeScript.version))…")
            try await upload(token, account)

            step("Turning on its address…")
            _ = try await call(token, "POST", "/accounts/\(account)/workers/scripts/\(BridgeDeployer.scriptName)/subdomain",
                               json: ["enabled": true, "previews_enabled": false])

            let host = "\(BridgeDeployer.scriptName).\(sub).workers.dev"
            step("Waiting for \(host) to answer…")
            let up = await waitUntilUp(host)

            // the connector of Idle Pro uses it at once
            let bridge = BridgeClient.shared
            bridge.server = host
            if bridge.enabled { bridge.connect() } else { bridge.enabled = true }
            phase = .done(up ? "Your bridge is ready: \(host)"
                             : "Your bridge is on \(host). A new address can take a few minutes to work: Idle Pro keeps trying.")
            log.append("Done.")
        } catch let e as CloudflareError {
            phase = .failed(e.message)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    // MARK: The steps

    private func accountID(_ token: String) async throws -> String {
        let r = try await call(token, "GET", "/accounts?per_page=5")
        guard let list = r as? [[String: Any]], let first = list.first, let id = first["id"] as? String else {
            throw CloudflareError("The token can't see your account. Create it with the template “Edit Cloudflare Workers”.")
        }
        return id
    }

    // the workers.dev name of the account (made now if the account never had one)
    private func subdomain(_ token: String, _ account: String) async throws -> String {
        if let r = try? await call(token, "GET", "/accounts/\(account)/workers/subdomain") as? [String: Any],
           let s = r["subdomain"] as? String, !s.isEmpty {
            return s
        }
        let letters = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        for _ in 0..<3 {
            let name = "idle-" + String((0..<6).map { _ in letters.randomElement()! })
            if let r = try? await call(token, "PUT", "/accounts/\(account)/workers/subdomain", json: ["subdomain": name]) as? [String: Any] {
                return r["subdomain"] as? String ?? name
            }
        }
        throw CloudflareError("Couldn't make your workers.dev address. Open dash.cloudflare.com › Workers & Pages once, then try again.")
    }

    private func scriptExists(_ token: String, _ account: String) async throws -> Bool {
        var req = request(token, "GET", "/accounts/\(account)/workers/scripts/\(BridgeDeployer.scriptName)/settings")
        req.timeoutInterval = 30
        let (_, resp) = try await URLSession.shared.data(for: req)
        return (resp as? HTTPURLResponse)?.statusCode == 200
    }

    // the code and its settings (like wrangler.jsonc): a module Worker with the Durable Object "Bridge"
    private func upload(_ token: String, _ account: String) async throws {
        var meta: [String: Any] = [
            "main_module": "index.js",
            "compatibility_date": BridgeScript.compatibilityDate,
            "bindings": [["type": "durable_object_namespace", "name": "BRIDGE", "class_name": "Bridge"]],
        ]
        var withMigration = meta
        withMigration["migrations"] = ["new_tag": "v1", "steps": [["new_sqlite_classes": ["Bridge"]]]]
        do {
            try await uploadOnce(token, account, withMigration)
        } catch let e as CloudflareError where e.message.lowercased().contains("migration") {
            // already made once (an update): the Durable Object is there, no migration again
            meta["migrations"] = nil
            try await uploadOnce(token, account, meta)
        }
    }

    private func uploadOnce(_ token: String, _ account: String, _ meta: [String: Any]) async throws {
        let boundary = "idle-\(UUID().uuidString)"
        var body = Data()
        func part(_ name: String, _ filename: String?, _ type: String, _ data: Data) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            var disp = "Content-Disposition: form-data; name=\"\(name)\""
            if let f = filename { disp += "; filename=\"\(f)\"" }
            body.append("\(disp)\r\nContent-Type: \(type)\r\n\r\n".data(using: .utf8)!)
            body.append(data)
            body.append("\r\n".data(using: .utf8)!)
        }
        part("metadata", nil, "application/json", try JSONSerialization.data(withJSONObject: meta))
        part("index.js", "index.js", "application/javascript+module", Data(BridgeScript.source.utf8))
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)
        var req = request(token, "PUT", "/accounts/\(account)/workers/scripts/\(BridgeDeployer.scriptName)")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body
        _ = try await send(req)
    }

    private func waitUntilUp(_ host: String) async -> Bool {
        guard let url = URL(string: "https://\(host)/") else { return false }
        for _ in 0..<20 {
            var req = URLRequest(url: url)
            req.timeoutInterval = 8
            req.cachePolicy = .reloadIgnoringLocalCacheData
            if let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200,
               String(decoding: d, as: UTF8.self).contains("Idle Bridge") {
                return true
            }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
        }
        return false
    }

    // MARK: Cloudflare API

    private func request(_ token: String, _ method: String, _ path: String) -> URLRequest {
        var req = URLRequest(url: URL(string: api + path)!)
        req.httpMethod = method
        req.timeoutInterval = 60
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return req
    }

    private func call(_ token: String, _ method: String, _ path: String, json: [String: Any]? = nil) async throws -> Any? {
        var req = request(token, method, path)
        if let j = json {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: j)
        }
        return try await send(req)
    }

    // the envelope of Cloudflare: { success, errors: [{code, message}], result }
    private func send(_ req: URLRequest) async throws -> Any? {
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let o = o, (o["success"] as? Bool) == true { return o["result"] }
        let errs = (o?["errors"] as? [[String: Any]]) ?? []
        let msg = errs.compactMap { $0["message"] as? String }.joined(separator: " · ")
        let codes = errs.compactMap { $0["code"] as? Int }
        if status == 401 || status == 403 || codes.contains(10000) || codes.contains(9109) {
            throw CloudflareError("Cloudflare refused the token: check that you copied it whole and that it was made with the template “Edit Cloudflare Workers”." + (msg.isEmpty ? "" : " (\(msg))"))
        }
        throw CloudflareError(msg.isEmpty ? "Cloudflare answered \(status)." : msg)
    }
}

struct CloudflareError: Error {
    let message: String
    init(_ m: String) { message = m }
}

// "1.1.0" < "1.2.0"
func bridgeVersionIsOlder(_ a: String, than b: String) -> Bool {
    let x = a.split(separator: ".").map { Int($0) ?? 0 }
    let y = b.split(separator: ".").map { Int($0) ?? 0 }
    for i in 0..<max(x.count, y.count) {
        let p = i < x.count ? x[i] : 0
        let q = i < y.count ? y[i] : 0
        if p != q { return p < q }
    }
    return false
}

// MARK: - The guide in the AI panel: make your bridge in three steps (or by hand)

struct BridgeSetupView: View {
    var update = false                  // the bridge is there but older than the one of the app
    @ObservedObject private var deployer = BridgeDeployer.shared
    @ObservedObject private var bridge = BridgeClient.shared
    @State private var tokenField = ""
    @State private var showManual = false
    @State private var confirmReplace = false

    init(update: Bool = false) {
        self.update = update
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if update {
                Text("Your bridge is version \(bridge.bridgeVersion ?? "?"); this Idle Pro has \(BridgeScript.version). Update it so everything works (for example, recognizing which AI is connected).")
                    .font(.system(size: 12)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("The bridge is a small free program in your own Cloudflare account: the AI app talks to it, and it talks to Idle Pro. Idle Pro can make it for you.")
                    .font(.system(size: 12)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
            }
            guideLine("1", "Make a free Cloudflare account (no card needed).") {
                linkButton("Open dash.cloudflare.com", "https://dash.cloudflare.com/sign-up")
            }
            guideLine("2", "Create an API token: My Profile › API Tokens › Create Token › template “Edit Cloudflare Workers” › Use template › Continue to summary › Create Token. Copy it.") {
                linkButton("Open API Tokens", "https://dash.cloudflare.com/profile/api-tokens")
            }
            guideLine("3", deployer.hasToken ? "Your token is saved. Make the bridge:" : "Paste the token here and make the bridge:") {
                tokenRow
                HStack(spacing: 8) {
                    VSButton(title: update ? "Update My Bridge" : "Create My Bridge",
                             enabled: deployer.hasToken && !deployer.working) {
                        deployer.deploy(replace: update)
                    }
                    if deployer.working { ProgressView().controlSize(.small) }
                }
                phaseView
            }
            Text("Idle Pro puts the bridge in your account (a Worker called idle-bridge), turns on its address and writes it in the connector. The token stays in the Keychain of this iPad, only to update the bridge later.")
                .font(.system(size: 11)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
            Button(showManual ? "Hide the steps by hand" : "Prefer to do it by hand?") {
                withAnimation(.easeOut(duration: 0.15)) { showManual.toggle() }
            }
            .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(VS.accent)
            if showManual { manual }
        }
        .onChange(of: deployer.phase) { _, p in if p == .askReplace { confirmReplace = true } }
        .confirmationDialog("A bridge called idle-bridge is already in your account", isPresented: $confirmReplace, titleVisibility: .visible) {
            Button("Replace It") { deployer.deploy(replace: true) }
            Button("Cancel", role: .cancel) { deployer.phase = .idle }
        } message: {
            Text("Idle Pro puts its version (\(BridgeScript.version)) in place of it. Connectors already added keep working with your secret address.")
        }
    }

    @ViewBuilder private var tokenRow: some View {
        if deployer.hasToken {
            HStack(spacing: 8) {
                Codicon(.key, size: 13, color: VS.descFg)
                Text("Cloudflare token saved").font(.system(size: 12)).foregroundStyle(VS.fg)
                Spacer()
                Button("Remove") { deployer.setToken("") }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(VS.descFg)
            }
        } else {
            HStack(spacing: 6) {
                SecureField("", text: $tokenField, prompt: Text("Cloudflare API token").foregroundStyle(Color(hex: 0x989898)))
                    .font(.system(size: 13, design: .monospaced)).foregroundStyle(VS.fg)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 8).frame(height: 28)
                    .background(VS.input)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(VS.inputBorder, lineWidth: 1))
                VSButton(title: "Save", enabled: !tokenField.trimmingCharacters(in: .whitespaces).isEmpty) {
                    deployer.setToken(tokenField)
                    tokenField = ""
                }
            }
        }
    }

    @ViewBuilder private var phaseView: some View {
        switch deployer.phase {
        case .idle, .askReplace:
            EmptyView()
        case .working(let s):
            Text(s).font(.system(size: 11)).foregroundStyle(VS.descFg)
        case .done(let s):
            HStack(alignment: .top, spacing: 6) {
                Codicon(.check, size: 13, color: Color(hex: 0x89D185))
                Text(s).font(.system(size: 12)).foregroundStyle(VS.fg).fixedSize(horizontal: false, vertical: true)
            }
        case .failed(let s):
            HStack(alignment: .top, spacing: 6) {
                Codicon(.error, size: 13, color: Color(hex: 0xF14C4C))
                Text(s).font(.system(size: 12)).foregroundStyle(Color(hex: 0xF48771)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var manual: some View {
        VStack(alignment: .leading, spacing: 6) {
            manualLine("1", "Get the idle-bridge folder (the code of the bridge) into a GitHub repository of yours.")
            manualLine("2", "On dash.cloudflare.com: Workers & Pages › Create › Import a repository, pick it, set Root directory to idle-bridge and Deploy.")
            manualLine("3", "Copy the address it gets (…workers.dev) and paste it in the field above.")
            HStack(spacing: 8) {
                Text("Code of the bridge: version \(BridgeScript.version)").font(.system(size: 11)).foregroundStyle(VS.descFg)
                Button("Copy the Code") { UIPasteboard.general.string = BridgeScript.source }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(VS.accent)
            }
        }
        .padding(.top, 2)
    }

    private func guideLine<C: View>(_ n: String, _ text: String, @ViewBuilder _ extra: () -> C) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(n).font(.system(size: 10, weight: .bold)).foregroundStyle(VS.fg)
                .frame(width: 16, height: 16)
                .background(Color.white.opacity(0.10), in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                Text(text).font(.system(size: 12)).foregroundStyle(VS.fg).fixedSize(horizontal: false, vertical: true)
                extra()
            }
        }
    }

    private func manualLine(_ n: String, _ t: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(n + ".").font(.system(size: 12, weight: .semibold)).foregroundStyle(VS.descFg)
            Text(t).font(.system(size: 12)).foregroundStyle(VS.descFg).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func linkButton(_ title: String, _ url: String) -> some View {
        Button {
            if let u = URL(string: url) { UIApplication.shared.open(u) }
        } label: {
            HStack(spacing: 4) {
                Text(title).font(.system(size: 12))
                Codicon(.linkExternal, size: 11, color: VS.accent)
            }
            .foregroundStyle(VS.accent)
        }
        .buttonStyle(.plain)
    }
}
