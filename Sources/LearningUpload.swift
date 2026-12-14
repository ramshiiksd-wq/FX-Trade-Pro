import SwiftUI

// 4.8.0: DAILY LEARNING UPLOAD. Every 6 h (app open or in the background poll) the app writes its data to your PRIVATE GitHub repo
// in the folder learning-data/, so the daily Claude learning run can read it without any manual export:
//   learning-data/signals.csv        every signal (sent / blocked + why / EA reject / Analyze) with TP / SL result  (SignalJournal)
//   learning-data/signals_summary.txt
//   learning-data/trades.csv         closed MT5 trades (Trade History)
//   learning-data/analyze_results.csv  Analyze paper results + Auto Pick log
// Needs a GitHub fine-grained token with ONLY this repository and Contents: Read and write. The token is typed in the app
// (saved in the app's settings on the phone), never in the code. Nothing else is sent anywhere.

enum LearningUpload {
    static let d = UserDefaults.standard
    static var on: Bool { get { d.bool(forKey: "lu_on") } set { d.set(newValue, forKey: "lu_on") } }
    static var token: String { get { d.string(forKey: "lu_token") ?? "" } set { d.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "lu_token") } }
    static var repo: String { get { d.string(forKey: "lu_repo") ?? "ramshiiksd-wq/FX-Trade-Pro" } set { d.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "lu_repo") } }
    static var last: TimeInterval { get { d.double(forKey: "lu_last") } set { d.set(newValue, forKey: "lu_last") } }
    static var status: String { get { d.string(forKey: "lu_status") ?? "" } set { d.set(newValue, forKey: "lu_status") } }
    private static var busy = false

    static func dueAndRun() async {
        guard on, !token.isEmpty, !busy, Date().timeIntervalSince1970 - last >= 6 * 3600 else { return }
        await run()
    }

    @discardableResult
    static func run() async -> Bool {
        guard !token.isEmpty else { status = "No token"; return false }
        busy = true; defer { busy = false }
        var analyze = AnalyzeTPStats.shared.csv()
        analyze += "\nAUTO PICK LOG\n" + AutoPick.log.joined(separator: "\n") + "\n"
        let files: [(String, String)] = [
            ("learning-data/signals.csv", SignalJournal.shared.csv()),
            ("learning-data/signals_summary.txt", SignalJournal.shared.summary()),
            ("learning-data/trades.csv", TradeHistoryStore.shared.csv()),
            ("learning-data/analyze_results.csv", analyze),
        ]
        var ok = 0
        var err = ""
        for (path, text) in files {
            if let e = await put(path: path, text: text) { err = e } else { ok += 1 }
        }
        let now = Date().timeIntervalSince1970
        if ok == files.count { last = now; status = "Uploaded \(TradeHistoryStore.dubai(now))" }
        else { status = "Upload failed (\(ok)/\(files.count)): \(err)" }
        return ok == files.count
    }

    /// GitHub REST: PUT /repos/{repo}/contents/{path} (needs the current file sha to replace it).
    private static func put(path: String, text: String) async -> String? {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/contents/\(path)") else { return "bad repo name" }
        func req(_ method: String) -> URLRequest {
            var r = URLRequest(url: url); r.httpMethod = method; r.timeoutInterval = 30
            r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            r.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
            return r
        }
        var sha: String? = nil
        if let (data, resp) = try? await URLSession.shared.data(for: req("GET")), (resp as? HTTPURLResponse)?.statusCode == 200,
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { sha = obj["sha"] as? String }
        var body: [String: Any] = ["message": "learning data " + TradeHistoryStore.dubai(Date().timeIntervalSince1970),
                                   "content": Data(text.utf8).base64EncodedString(), "branch": "main"]
        if let s = sha { body["sha"] = s }
        var r = req("PUT")
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let (_, resp) = try? await URLSession.shared.data(for: r) else { return "no connection" }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 200 || code == 201 { return nil }
        return code == 401 ? "token wrong or expired" : (code == 403 || code == 404 ? "token has no write access to \(repo)" : "GitHub \(code)")
    }
}

struct LearningUploadCard: View {
    @State private var on = LearningUpload.on
    @State private var token = LearningUpload.token
    @State private var repo = LearningUpload.repo
    @State private var status = LearningUpload.status
    @State private var running = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { on }, set: { on = $0; LearningUpload.on = $0 })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("DAILY LEARNING UPLOAD \(on ? "ON" : "OFF")").font(.caption.bold()).foregroundColor(on ? .green : .white)
                    Text("Every 6 h the app saves the Signal log, trades and Analyze results to learning-data/ in your private GitHub repo, so the daily Claude learning run can study them. Needs a GitHub fine-grained token: only this repo, Contents Read and write.")
                        .font(.caption2).foregroundColor(.gray)
                }
            }.tint(.green)
            TextField("owner/repo", text: $repo).font(.caption.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                .onSubmit { LearningUpload.repo = repo }.textFieldStyle(.roundedBorder)
            SecureField("GitHub token (github_pat_…)", text: $token).font(.caption.monospaced())
                .onSubmit { LearningUpload.token = token }.textFieldStyle(.roundedBorder)
            Button {
                LearningUpload.repo = repo; LearningUpload.token = token
                running = true
                Task { _ = await LearningUpload.run(); status = LearningUpload.status; running = false }
            } label: { Text(running ? "Uploading…" : "Save token + upload now").font(.caption.bold()) }
                .buttonStyle(.bordered).disabled(running || token.isEmpty)
            if !status.isEmpty { Text(status).font(.caption2).foregroundColor(status.hasPrefix("Uploaded") ? .green : .red) }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.05)))
    }
}
