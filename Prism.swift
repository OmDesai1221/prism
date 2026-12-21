// Prism — a liquid-glass prompt engineer that lives on your Mac desktop.
// Rough idea in, a ready-to-use prompt out, written by Google Gemini (free API key) and shown right in the card.
// Accent colour comes from your wallpaper; each task type has its own living background.
import Cocoa
import Carbon
import Security
import ServiceManagement
import AVFoundation
import Speech

// MARK: - Task types

struct Mode {
    let name: String, symbol: String, question: String, placeholder: String, hint: String
    var skill: String? = nil, skillName: String? = nil
}


let modes: [Mode] = [
    Mode(name: "Auto", symbol: "sparkles", question: "What are you working on?",
         placeholder: "Ask me anything — I'll turn it into a perfect prompt",
         hint: "Decide the task type yourself (coding, research, writing, analysis, development, or other) and tailor the prompt to it."),
    Mode(name: "Code", symbol: "chevron.left.forwardslash.chevron.right", question: "What are we coding?",
         placeholder: "e.g. a Python script that renames photos by date",
         hint: "It is a coding task: cover language/stack and versions, inputs and outputs, edge cases, error handling, tests and short comments."),
    Mode(name: "Decide", symbol: "scale.3d", question: "What are you choosing between?",
         placeholder: "e.g. MacBook Air vs ThinkPad X1 for data work",
         hint: """
         It is a decision between options (products, tools, plans or services). Make the assistant: define the decision, goal and constraints (stating assumptions if facts are missing); list the real options and a starting hypothesis; keep only the factors that can change the decision; check them with current facts and exact figures; say whether the hypothesis held; and commit to one clear choice.
         Spell out this answer order in the Output format section: first line is the recommendation and the main reason; a comparison table with options as columns and practical factors as rows (cost, effort, limits, risks, fit) using real values with units and ending in a Verdict row; a short list of what was not considered and why; one line per reasoning step; one next action.
         Tailor every step to the actual options in the request. Put the user's needs, budget and priorities as [placeholders] if they are not stated.
         """),
    Mode(name: "Reviews", symbol: "star.bubble", question: "What should we check reviews for?",
         placeholder: "e.g. are the reviews for these earbuds real?",
         hint: """
         It is a review-authenticity check of a product, brand, website or service. Make the assistant browse current sources and cite them, choosing sources by category (forums and community threads, marketplace reviews from verified buyers, independent review sites, map reviews for local services, app store reviews for apps).
         It must separate real scams from poor service and one-off rants, give most weight to detailed mid-rated and long-term reviews, look for signs of fake or paid reviews (sudden bursts of perfect ratings, generic praise, reviews of a different product, brand-new accounts), never average ratings across sites, and say clearly when there is too little independent evidence.
         Spell out this answer order in the Output format section: a verdict (Legit, Proceed with Caution, High Manipulation Risk, or Likely Scam) with a one or two sentence consensus; a table of sources, real signal and red flags; confirmed pros and recurring flaws; a scam and red-flag verdict.
         """),
    Mode(name: "Research", symbol: "magnifyingglass", question: "What should we dig into?",
         placeholder: "e.g. best budget areas to stay in Da Nang",
         hint: "It is a research task: cover scope, depth and time frame, credible sources with citations, conflicting views and a summary of findings."),
    Mode(name: "Write", symbol: "pencil.line", question: "What are we writing?",
         placeholder: "e.g. a polite follow-up email to a client",
         hint: "It is a writing task: cover audience, tone, length, structure, key points and what to avoid."),
    Mode(name: "Analyze", symbol: "chart.bar.xaxis", question: "What are we making sense of?",
         placeholder: "e.g. find why sales dropped last quarter",
         hint: "It is an analysis task: cover the data, the questions, method, metrics, assumptions and the deliverable (tables, charts, recommendations)."),
    Mode(name: "Build", symbol: "hammer", question: "What are we shipping?",
         placeholder: "e.g. a grocery ordering app with delivery tracking",
         hint: "It is a development or project task: cover requirements, architecture, a step-by-step plan, tech choices with reasons and acceptance criteria."),
]

func systemInstruction(mode: Int) -> String {
    let m = modes[max(0, min(mode, modes.count - 1))]
    var hint = m.hint
    if let skill = m.skill {
        hint += "\nWrite the prompt so the assistant applies every step, rule and required output order of this skill to the request, naming the real options, product or place. Leave nothing out. The full skill text will also be attached under the prompt, word for word, so do not paste it yourself.\n--- SKILL START ---\n" + skill + "\n--- SKILL END ---"
    }
    let today = Date().formatted(date: .long, time: .omitted)
    return """
    You are an expert prompt engineer. The user gives a rough request. Rewrite it as the single best ready-to-use prompt for an AI assistant.
    Today's date is \(today). Use it for anything time-sensitive (prices, models, \"current\" data) and never assume an older year.
    \(hint)
    Silently infer the real goal, the audience and missing details. Never answer the request itself.
    Use exactly these plain-text sections, each heading on its own line followed by a colon:
    Role:
    Context:
    Task:
    Constraints:
    Output format:
    Quality checks:
    Under Task, use numbered steps. Use [square-bracket placeholders] only for facts that are truly unknown.
    Make the prompt specific to the request, tell the assistant to ask clarifying questions only if something critical is missing, and keep it tight: every line must change the result.
    Write your reply in plain text (no asterisks, no pound signs, no code fences) and give only the prompt, with no intro or closing remarks.
    Do not add rules about markdown or formatting to the prompt unless the request is about formatting.
    """
}

/// Adds the mode's skill, unchanged, under the prompt so the assistant follows it exactly
func withSkill(_ prompt: String, mode: Int) -> String {
    let m = modes[max(0, min(mode, modes.count - 1))]
    guard let skill = m.skill, let name = m.skillName else { return prompt }
    return prompt + "\n\nMethod to follow exactly (\(name) skill, word for word):\n\n" + skill
}

// MARK: - Gemini (free API key from Google AI Studio, kept in your Mac's Keychain)

enum KeyStore {
    static let service = "app.prism.prompt.gemini"
    private static let retired = "retired-"
    private static var known: String?                              // read once, then kept in memory while Prism runs

    /// macOS asks for a password when one build opens a key saved by another, so every build keeps its own copy under this name
    private static var mine: String {
        let file = Bundle.main.executableURL.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path) }
        return "build-\((file?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
    }

    /// Saved keys, newest first. Only looks at names and dates, so macOS never asks for a password here.
    private static func saved() -> [(name: String, item: AnyObject)] {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecReturnAttributes as String: true, kSecReturnRef as String: true,
                                kSecMatchLimit as String: kSecMatchLimitAll]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let all = out as? [[String: Any]] else { return [] }
        func date(_ d: [String: Any]) -> Date { d[kSecAttrModificationDate as String] as? Date ?? .distantPast }
        return all.sorted { date($0) > date($1) }.compactMap { d in
            let name = d[kSecAttrAccount as String] as? String ?? ""
            guard !name.hasPrefix(retired), let item = d[kSecValueRef as String] else { return nil }
            return (name, item as AnyObject)
        }
    }
    private static func only(_ item: AnyObject) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecMatchItemList as String: [item]]
    }
    private static func open(_ item: AnyObject) -> String? {
        var q = only(item)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data,
              let s = String(data: d, encoding: .utf8), !s.isEmpty else { return nil }
        return s
    }
    /// A build may not delete another build's key, but it may overwrite it (macOS ignores an empty value, so a word goes in)
    private static func remove(_ item: AnyObject) {
        if SecItemDelete(only(item) as CFDictionary) == errSecSuccess { return }
        SecItemUpdate(only(item) as CFDictionary, [kSecValueData as String: Data("removed".utf8),
                                                   kSecAttrAccount as String: retired + UUID().uuidString] as CFDictionary)
    }

    static var exists: Bool { known != nil || !saved().isEmpty }

    static func get() -> String? {
        if let k = known { return k }
        let all = saved()
        if let own = all.first(where: { $0.name == mine }), let s = open(own.item) { known = s; return s }
        // First time after an update: macOS asks once here, then this build has its own copy
        guard let newest = all.first(where: { $0.name != mine }), let s = open(newest.item) else { return nil }
        set(s)
        return s
    }
    static func set(_ value: String?) {
        known = nil
        let name = mine
        for own in saved() where own.name == name { remove(own.item) }
        if let v = value, !v.isEmpty {
            known = v
            let add: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                      kSecAttrAccount as String: name, kSecValueData as String: Data(v.utf8)]
            guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess,
                  let own = saved().first(where: { $0.name == name }), open(own.item) == v else { return }   // keep the old copy if saving failed
        }
        for old in saved() where old.name != name { remove(old.item) }
    }
}

enum GeminiError: Error { case badKey(String), busy(String), other(String) }

/// Tries Google's "latest Flash" alias first, then the lighter one if the first is busy or missing.
func askGemini(_ rough: String, mode: Int, key: String, done: @escaping (Result<(text: String, model: String), GeminiError>) -> Void) {
    // Fast model first (about 5-10 s); the bigger Flash model, told to think briefly, is the backup
    let models = ["gemini-flash-lite-latest", "gemini-flash-latest"]
    var trail: [String] = []
    func attempt(_ i: Int) {
        let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(models[i]):generateContent")!
        var req = URLRequest(url: url, timeoutInterval: i == 0 ? 30 : 45)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": systemInstruction(mode: mode)]]],
            "contents": [["role": "user", "parts": [["text": "Rough request:\n" + rough]]]],
            "generationConfig": ["temperature": 0.4],
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        URLSession.shared.dataTask(with: req) { data, response, error in
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            if code == 200,
               let cands = json?["candidates"] as? [[String: Any]],
               let content = cands.first?["content"] as? [String: Any],
               let parts = content["parts"] as? [[String: Any]] {
                let text = parts.compactMap { p -> String? in
                    if (p["thought"] as? Bool) == true { return nil }
                    return p["text"] as? String
                }.joined()
                    .replacingOccurrences(of: "```", with: "")
                    .replacingOccurrences(of: "**", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let label = (trail + [models[i]]).joined(separator: " → ")
                DispatchQueue.main.async {
                    done(text.isEmpty ? .failure(.other("Gemini sent an empty reply. Try again.")) : .success((text, label)))
                }
                return
            }
            if code != 400 && code != 401 && code != 403 && i + 1 < models.count {
                trail.append("\(models[i]) failed (\(code == 0 ? "timeout" : String(code)))")
                attempt(i + 1); return
            }
            let message = ((json?["error"] as? [String: Any])?["message"] as? String) ?? error?.localizedDescription ?? "No answer from Gemini."
            let full = "\(code) \(message)"
            let result: GeminiError = (code == 400 || code == 401 || code == 403) && message.lowercased().contains("key") ? .badKey(full)
                : code == 429 ? .busy(full) : .other(full)
            DispatchQueue.main.async { done(.failure(result)) }
        }.resume()
    }
    attempt(0)
}

// MARK: - Colour from the wallpaper

let fallbackAccent = NSColor(srgbRed: 0.62, green: 0.25, blue: 0.95, alpha: 1)

func wallpaperAccent() -> NSColor {
    guard let screen = NSScreen.main,
          let url = NSWorkspace.shared.desktopImageURL(for: screen),
          let image = NSImage(contentsOf: url),
          let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return fallbackAccent }
    let n = 32
    var px = [UInt8](repeating: 0, count: n * n * 4)
    guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return fallbackAccent }
    ctx.interpolationQuality = .medium
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
    var scored: [(score: CGFloat, color: NSColor)] = []
    for i in stride(from: 0, to: px.count, by: 4) {
        let c = NSColor(srgbRed: CGFloat(px[i]) / 255, green: CGFloat(px[i + 1]) / 255, blue: CGFloat(px[i + 2]) / 255, alpha: 1)
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        scored.append((s * b, c))
    }
    let top = scored.sorted { $0.score > $1.score }.prefix(max(1, scored.count / 10))
    guard let best = top.first, best.score > 0.12 else { return fallbackAccent }
    var r: CGFloat = 0, g: CGFloat = 0, bl: CGFloat = 0
    for t in top { r += t.color.redComponent; g += t.color.greenComponent; bl += t.color.blueComponent }
    let k = CGFloat(top.count)
    let avg = NSColor(srgbRed: r / k, green: g / k, blue: bl / k, alpha: 1)
    var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    avg.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
    return NSColor(hue: h, saturation: max(s, 0.55), brightness: max(b, 0.85), alpha: 1)
}

func companion(_ c: NSColor) -> NSColor {
    var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    c.usingColorSpace(.sRGB)?.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
    return NSColor(hue: (h + 0.09).truncatingRemainder(dividingBy: 1), saturation: s, brightness: b, alpha: 1)
}

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: a).cgColor
}

func loop(_ keyPath: String, from: Any?, to: Any?, duration: Double, reverse: Bool = false, additive: Bool = false, delay: Double = 0) -> CABasicAnimation {
    let a = CABasicAnimation(keyPath: keyPath)
    a.fromValue = from; a.toValue = to
    a.duration = duration
    a.autoreverses = reverse
    a.repeatCount = .infinity
    a.isAdditive = additive
    a.beginTime = CACurrentMediaTime() + delay
    a.timingFunction = CAMediaTimingFunction(name: reverse ? .easeInEaseOut : .linear)
    return a
}

// MARK: - Living backgrounds (Core Animation: drawn by the graphics chip, paused when hidden)

final class ThemeView: NSView {
    private var mode = 0
    private var scene: CALayer?
    private var lastSize = CGSize.zero
    var accent = fallbackAccent

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        if bounds.size != lastSize, bounds.width > 10 { lastSize = bounds.size; rebuild(animated: false) }
    }

    func show(_ m: Int, animated: Bool) {
        guard m != mode || scene == nil else { return }
        mode = m
        rebuild(animated: animated)
    }

    func rebuild(animated: Bool) {
        let old = scene
        let s = makeScene(mode, bounds.size)
        scene = s
        if let s { s.opacity = animated ? 0 : 1; layer?.addSublayer(s) }
        CATransaction.begin()
        CATransaction.setAnimationDuration(animated ? 0.45 : 0)
        CATransaction.setCompletionBlock { old?.removeFromSuperlayer() }
        s?.opacity = 1
        old?.opacity = 0
        CATransaction.commit()
    }

    func setPaused(_ paused: Bool) {
        guard let l = layer else { return }
        if paused, l.speed != 0 {
            let t = l.convertTime(CACurrentMediaTime(), from: nil)
            l.speed = 0; l.timeOffset = t
        } else if !paused, l.speed == 0 {
            let t = l.timeOffset
            l.speed = 1; l.timeOffset = 0; l.beginTime = 0
            l.beginTime = l.convertTime(CACurrentMediaTime(), from: nil) - t
        }
    }

    private func makeScene(_ m: Int, _ size: CGSize) -> CALayer? {
        let b = CGRect(origin: .zero, size: size)
        switch modes[m].name {
        case "Code": return codeScene(b)
        case "Decide": return decideScene(b)
        case "Reviews": return reviewsScene(b)
        case "Research": return researchScene(b)
        case "Write": return writeScene(b)
        case "Analyze": return analyzeScene(b)
        case "Build": return buildScene(b)
        default: return nil                     // Auto: clear glass, your wallpaper shows
        }
    }

    private func base(_ b: CGRect, _ color: CGColor) -> CALayer {
        let l = CALayer(); l.frame = b; l.backgroundColor = color; l.masksToBounds = true
        return l
    }

    /// Code: near-black, lines of code scrolling up like a terminal
    private func codeScene(_ b: CGRect) -> CALayer {
        let l = base(b, rgb(0.02, 0.03, 0.03, 0.92))
        let lines = [
            "import Foundation", "struct Prompt: Codable { var role, task: String }",
            "func refine(_ idea: String) async throws -> Prompt {", "    let context = try await gather(idea)",
            "    guard !context.isEmpty else { throw .empty }", "    return Prompt(role: expert, task: plan)", "}",
            "const prompt = await prism.refine(idea);", "SELECT idea, score FROM drafts WHERE score > 0.9;",
            "def optimise(p): return p.strip().capitalize()", "for step in plan.steps { try run(step) }",
            "git commit -m \"ship the perfect prompt\"", "npm run build && npm run deploy",
            "if output.isValid { return output }", "let tokens = idea.split(separator: \" \")",
            "async let draft = model.generate(prompt)", "// TODO: edge cases, tests, docs",
            "export default function App() { return <Prism/> }", "while !done { iterate() }",
            "curl -s api/refine -d @idea.json | jq .prompt",
        ]
        var text = ""
        for i in 0..<40 { text += String(repeating: " ", count: (i * 7) % 5) + lines[(i * 13) % lines.count] + "\n" }
        let blockH = CGFloat(40) * 15
        for col in 0..<2 {
            let t = CATextLayer()
            t.string = text + text
            t.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
            t.fontSize = 10.5
            t.foregroundColor = rgb(0.35, 0.95, 0.55, col == 0 ? 0.30 : 0.14)
            t.contentsScale = 2
            t.alignmentMode = .left
            t.frame = CGRect(x: 18 + CGFloat(col) * b.width * 0.5, y: b.height - blockH * 2 + blockH, width: b.width, height: blockH * 2)
            t.add(loop("position.y", from: t.position.y, to: t.position.y + blockH, duration: col == 0 ? 38 : 55), forKey: "scroll")
            l.addSublayer(t)
        }
        let fade = CAGradientLayer()
        fade.frame = b
        fade.colors = [rgb(0.02, 0.03, 0.03, 0.85), rgb(0.02, 0.03, 0.03, 0), rgb(0.02, 0.03, 0.03, 0.85)]
        fade.locations = [0, 0.5, 1]
        l.addSublayer(fade)
        return l
    }

    /// Decide: deep violet, two options glowing in turn on either side of a dividing line
    private func decideScene(_ b: CGRect) -> CALayer {
        let l = base(b, rgb(0.07, 0.04, 0.15, 0.90))
        for (i, x) in [b.width * 0.22, b.width * 0.78].enumerated() {
            let g = CAGradientLayer()
            g.type = .radial
            let d = b.width * 0.7
            g.frame = CGRect(x: x - d / 2, y: b.height * 0.5 - d / 2, width: d, height: d)
            g.colors = [(i == 0 ? accent : companion(accent)).withAlphaComponent(0.45).cgColor, NSColor.clear.cgColor]
            g.startPoint = CGPoint(x: 0.5, y: 0.5); g.endPoint = CGPoint(x: 1, y: 1)
            g.opacity = 0.3
            g.add(loop("opacity", from: 0.15, to: 0.9, duration: 2.6, reverse: true, delay: i == 0 ? 0 : 2.6), forKey: "weigh")
            l.addSublayer(g)
        }
        let line = CAShapeLayer()
        let p = CGMutablePath()
        p.move(to: CGPoint(x: b.width / 2, y: 0)); p.addLine(to: CGPoint(x: b.width / 2, y: b.height))
        line.path = p
        line.strokeColor = rgb(1, 1, 1, 0.14)
        line.lineWidth = 1
        line.lineDashPattern = [4, 6]
        line.add(loop("lineDashPhase", from: 0, to: 20, duration: 2), forKey: "dash")
        l.addSublayer(line)
        return l
    }

    /// Reviews: warm dark with stars drifting down; a few fade out like fake ones being filtered
    private func reviewsScene(_ b: CGRect) -> CALayer {
        let l = base(b, rgb(0.10, 0.07, 0.02, 0.90))
        var rng = SystemRandomNumberGenerator()
        for i in 0..<22 {
            let t = CATextLayer()
            let size = CGFloat.random(in: 12...26, using: &rng)
            let real = i % 4 != 0
            t.string = real ? "★" : "☆"
            t.fontSize = size
            t.foregroundColor = real ? rgb(1, 0.78, 0.3, .random(in: 0.18...0.4, using: &rng)) : rgb(1, 1, 1, 0.12)
            t.contentsScale = 2
            t.frame = CGRect(x: .random(in: 0...b.width, using: &rng), y: .random(in: 0...b.height, using: &rng), width: size * 1.3, height: size * 1.3)
            t.add(loop("position", from: NSValue(point: .zero), to: NSValue(point: NSPoint(x: .random(in: -10...10, using: &rng), y: -.random(in: 40...90, using: &rng))),
                       duration: .random(in: 7...13, using: &rng), reverse: true, additive: true), forKey: "fall")
            if !real { t.add(loop("opacity", from: 1, to: 0.1, duration: .random(in: 2...4, using: &rng), reverse: true), forKey: "fade") }
            l.addSublayer(t)
        }
        return l
    }

    /// Research: deep navy with twinkling, drifting stars
    private func researchScene(_ b: CGRect) -> CALayer {
        let l = base(b, rgb(0.03, 0.05, 0.13, 0.90))
        var rng = SystemRandomNumberGenerator()
        for i in 0..<46 {
            let d = CGFloat.random(in: 1.5...3.4, using: &rng)
            let dot = CALayer()
            dot.frame = CGRect(x: .random(in: 0...b.width, using: &rng), y: .random(in: 0...b.height, using: &rng), width: d, height: d)
            dot.cornerRadius = d / 2
            dot.backgroundColor = (i % 5 == 0 ? accent.withAlphaComponent(0.9) : NSColor.white).cgColor
            dot.opacity = 0.2
            dot.add(loop("opacity", from: 0.15, to: 0.85, duration: .random(in: 2...5, using: &rng), reverse: true,
                         delay: .random(in: 0...3, using: &rng)), forKey: "twinkle")
            dot.add(loop("position", from: NSValue(point: .zero),
                         to: NSValue(point: NSPoint(x: .random(in: -18...18, using: &rng), y: .random(in: -18...18, using: &rng))),
                         duration: .random(in: 8...14, using: &rng), reverse: true, additive: true), forKey: "drift")
            l.addSublayer(dot)
        }
        let glow = CAGradientLayer()
        glow.type = .radial
        glow.frame = CGRect(x: b.width * 0.45, y: -b.height * 0.2, width: b.width * 0.9, height: b.width * 0.9)
        glow.colors = [accent.withAlphaComponent(0.25).cgColor, accent.withAlphaComponent(0).cgColor]
        glow.startPoint = CGPoint(x: 0.5, y: 0.5); glow.endPoint = CGPoint(x: 1, y: 1)
        l.addSublayer(glow)
        return l
    }

    /// Write: warm dark paper with large letters floating up slowly
    private func writeScene(_ b: CGRect) -> CALayer {
        let l = base(b, rgb(0.11, 0.08, 0.06, 0.90))
        let glyphs = ["A", "a", "“", "”", "&", "¶", "§", "g", "R", "e", "Q", "?", "w", "ß"]
        var rng = SystemRandomNumberGenerator()
        for (i, g) in glyphs.enumerated() {
            let t = CATextLayer()
            let size = CGFloat.random(in: 26...64, using: &rng)
            t.string = g
            t.font = NSFont(name: "New York", size: size) ?? NSFont(name: "Georgia", size: size)
            t.fontSize = size
            t.foregroundColor = rgb(1, 0.92, 0.8, .random(in: 0.06...0.15, using: &rng))
            t.contentsScale = 2
            t.frame = CGRect(x: CGFloat(i) / CGFloat(glyphs.count) * b.width + .random(in: -10...10, using: &rng),
                             y: .random(in: 0...b.height, using: &rng), width: size * 1.2, height: size * 1.3)
            t.add(loop("position", from: NSValue(point: .zero), to: NSValue(point: NSPoint(x: 0, y: .random(in: 30...60, using: &rng))),
                       duration: .random(in: 10...18, using: &rng), reverse: true, additive: true), forKey: "float")
            t.add(loop("transform.rotation.z", from: -0.08, to: 0.08, duration: .random(in: 7...12, using: &rng), reverse: true), forKey: "sway")
            l.addSublayer(t)
        }
        return l
    }

    /// Analyze: dark teal with a faint grid and bars that rise and fall
    private func analyzeScene(_ b: CGRect) -> CALayer {
        let l = base(b, rgb(0.02, 0.08, 0.10, 0.90))
        let grid = CAShapeLayer()
        let p = CGMutablePath()
        stride(from: CGFloat(0), through: b.height, by: 28).forEach { y in p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: b.width, y: y)) }
        grid.path = p
        grid.strokeColor = rgb(1, 1, 1, 0.05)
        grid.lineWidth = 1
        l.addSublayer(grid)
        var rng = SystemRandomNumberGenerator()
        let count = 16
        let w = b.width / CGFloat(count)
        for i in 0..<count {
            let bar = CAGradientLayer()
            bar.colors = [rgb(0.25, 0.85, 0.85, 0.30), rgb(0.25, 0.85, 0.85, 0.04)]
            bar.startPoint = CGPoint(x: 0.5, y: 1); bar.endPoint = CGPoint(x: 0.5, y: 0)
            bar.anchorPoint = CGPoint(x: 0.5, y: 0)
            let h1 = CGFloat.random(in: 0.12...0.45, using: &rng) * b.height
            let h2 = CGFloat.random(in: 0.2...0.7, using: &rng) * b.height
            bar.bounds = CGRect(x: 0, y: 0, width: w * 0.62, height: h1)
            bar.position = CGPoint(x: (CGFloat(i) + 0.5) * w, y: 0)
            bar.cornerRadius = 3
            bar.add(loop("bounds.size.height", from: h1, to: h2, duration: .random(in: 2.5...5, using: &rng), reverse: true,
                         delay: .random(in: 0...2, using: &rng)), forKey: "rise")
            l.addSublayer(bar)
        }
        return l
    }

    /// Build: blueprint blue with a grid that slides slowly
    private func buildScene(_ b: CGRect) -> CALayer {
        let l = base(b, rgb(0.03, 0.09, 0.22, 0.90))
        let step: CGFloat = 24
        let grid = CAShapeLayer()
        let big = b.insetBy(dx: -step * 2, dy: -step * 2)
        let p = CGMutablePath()
        stride(from: big.minX, through: big.maxX, by: step).forEach { x in p.move(to: CGPoint(x: x, y: big.minY)); p.addLine(to: CGPoint(x: x, y: big.maxY)) }
        stride(from: big.minY, through: big.maxY, by: step).forEach { y in p.move(to: CGPoint(x: big.minX, y: y)); p.addLine(to: CGPoint(x: big.maxX, y: y)) }
        grid.path = p
        grid.frame = b
        grid.strokeColor = rgb(0.6, 0.8, 1, 0.10)
        grid.lineWidth = 1
        grid.add(loop("position", from: NSValue(point: .zero), to: NSValue(point: NSPoint(x: step, y: -step)), duration: 5, additive: true), forKey: "slide")
        l.addSublayer(grid)
        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: b.width * 0.62, y: b.height * 0.55, width: 120, height: 120), transform: nil)
        ring.fillColor = nil
        ring.strokeColor = rgb(0.6, 0.8, 1, 0.16)
        ring.lineDashPattern = [6, 6]
        ring.lineWidth = 1.2
        ring.add(loop("lineDashPhase", from: 0, to: 24, duration: 3), forKey: "dash")
        l.addSublayer(ring)
        return l
    }
}

// MARK: - Small views

final class WidgetWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            NSApp.activate(ignoringOtherApps: true)
            makeKey()
        }
        super.sendEvent(event)
    }
}

final class PassThroughLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class RimView: NSView {
    let gradient = CAGradientLayer()
    let shape = CAShapeLayer()
    var radius: CGFloat = 28
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(gradient)
        shape.fillColor = nil
        shape.strokeColor = NSColor.white.cgColor
        shape.lineWidth = 1.5
        gradient.mask = shape
        gradient.startPoint = CGPoint(x: 0, y: 1)
        gradient.endPoint = CGPoint(x: 1, y: 0)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    func tint(_ a: NSColor) {
        gradient.colors = [a.withAlphaComponent(0.9).cgColor, NSColor.white.withAlphaComponent(0.10).cgColor,
                           companion(a).withAlphaComponent(0.95).cgColor]
        gradient.locations = [0, 0.5, 1]
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        gradient.frame = bounds
        shape.frame = bounds
        shape.path = CGPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), cornerWidth: radius, cornerHeight: radius, transform: nil)
        CATransaction.commit()
    }
}

final class BarView: NSView {
    let wash = CAGradientLayer()
    init(radius: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        wash.startPoint = CGPoint(x: 0, y: 0.5)
        wash.endPoint = CGPoint(x: 1, y: 0.5)
        layer?.addSublayer(wash)
    }
    required init?(coder: NSCoder) { fatalError() }
    func tint(_ a: NSColor, strength: CGFloat) {
        wash.colors = [a.withAlphaComponent(0.42 * strength).cgColor, NSColor.white.withAlphaComponent(0.16 * strength).cgColor,
                       companion(a).withAlphaComponent(0.22 * strength).cgColor]
        wash.locations = [0, 0.55, 1]
    }
    func glow(_ on: Bool, color: NSColor) {
        CATransaction.begin(); CATransaction.setAnimationDuration(0.25)
        layer?.borderColor = on ? color.withAlphaComponent(0.8).cgColor : NSColor.white.withAlphaComponent(0.14).cgColor
        CATransaction.commit()
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        wash.frame = bounds
        CATransaction.commit()
    }
}

/// Buttons that light up on hover and dip when pressed
class HoverButton: NSButton {
    var hovering = false
    private var area: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let a = area { removeTrackingArea(a) }
        let a = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(a); area = a
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; animateStyle() }
    override func mouseExited(with event: NSEvent) { hovering = false; animateStyle() }
    override func mouseDown(with event: NSEvent) {
        CATransaction.begin(); CATransaction.setAnimationDuration(0.08)
        layer?.opacity = 0.65
        CATransaction.commit()
        super.mouseDown(with: event)
        CATransaction.begin(); CATransaction.setAnimationDuration(0.25)
        layer?.opacity = 1
        CATransaction.commit()
    }
    func animateStyle() {
        CATransaction.begin(); CATransaction.setAnimationDuration(0.2)
        style()
        CATransaction.commit()
    }
    func style() {}
}

final class RoundButton: HoverButton {
    var fill: NSColor = .clear { didSet { style() } }
    init(symbol: String, label: String, size: CGFloat, filled: Bool, target: AnyObject?, action: Selector) {
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: size * 0.42, weight: filled ? .bold : .regular))
        imagePosition = .imageOnly
        isBordered = false
        bezelStyle = .regularSquare
        contentTintColor = .white
        toolTip = label
        self.target = target; self.action = action
        wantsLayer = true
        layer?.cornerRadius = size / 2
        layer?.shadowOffset = .zero
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size).isActive = true
        heightAnchor.constraint(equalToConstant: size).isActive = true
        style()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func style() {
        let solid = fill.alphaComponent > 0.5
        layer?.backgroundColor = (hovering ? (solid ? fill.highlight(withLevel: 0.18) ?? fill : NSColor.white.withAlphaComponent(0.16))
                                           : (solid ? fill : fill)).cgColor
        layer?.shadowColor = (solid ? fill : NSColor.white).cgColor
        layer?.shadowOpacity = solid ? (hovering ? 0.95 : 0.6) : (hovering ? 0.25 : 0)
        layer?.shadowRadius = hovering ? 16 : 9
    }
}

/// The chip row: scrolls sideways (trackpad or mouse wheel) and fades out at the right edge
final class ChipScroller: NSScrollView {
    private let fade = CAGradientLayer()
    override func layout() {
        super.layout()
        wantsLayer = true
        fade.startPoint = CGPoint(x: 0, y: 0.5); fade.endPoint = CGPoint(x: 1, y: 0.5)
        let atEnd = contentView.bounds.maxX >= (documentView?.frame.width ?? 0) - 4
        fade.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.black.withAlphaComponent(atEnd ? 1 : 0).cgColor]
        fade.locations = [0, 0.88, 1]
        fade.frame = bounds
        layer?.mask = fade
    }
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX), let doc = documentView {
            var o = contentView.bounds.origin
            o.x = max(0, min(doc.frame.width - contentView.bounds.width, o.x - event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 8)))
            contentView.scroll(to: o)
            reflectScrolledClipView(contentView)
            needsLayout = true
        } else {
            super.scrollWheel(with: event)
            needsLayout = true
        }
    }
}

/// Small capsule button with an icon and a word (Clear)
final class PillButton: HoverButton {
    init(title: String, symbol: String, target: AnyObject?, action: Selector) {
        super.init(frame: .zero)
        isBordered = false
        bezelStyle = .regularSquare
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)?.withSymbolConfiguration(.init(pointSize: 9, weight: .bold))
        imagePosition = .imageLeading
        imageHugsTitle = true
        contentTintColor = .white
        attributedTitle = NSAttributedString(string: " " + title, attributes: [
            .foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold)])
        self.target = target; self.action = action
        toolTip = "Clear the idea and the prompt"
        wantsLayer = true
        layer?.cornerRadius = 14
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 28).isActive = true
        widthAnchor.constraint(equalToConstant: 72).isActive = true
        style()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func style() {
        layer?.backgroundColor = NSColor.white.withAlphaComponent(hovering ? 0.22 : 0.10).cgColor
    }
}

/// One task chip: icon over a short name
final class ModeChip: HoverButton {
    var isOn = false { didSet { animateStyle() } }
    var accent: NSColor = fallbackAccent { didSet { style() } }
    private let icon = NSImageView()
    private let text = NSTextField(labelWithString: "")
    init(index: Int, mode: Mode, target: AnyObject?, action: Selector) {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        bezelStyle = .regularSquare
        tag = index
        self.target = target; self.action = action
        toolTip = mode.name
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.borderWidth = 1
        layer?.shadowOffset = .zero
        icon.image = NSImage(systemSymbolName: mode.symbol, accessibilityDescription: mode.name)?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .semibold))
        text.stringValue = mode.name
        text.font = .systemFont(ofSize: 10.5, weight: .semibold)
        text.alignment = .center
        for v in [icon, text] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 52),
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            text.centerXAnchor.constraint(equalTo: centerXAnchor),
            text.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 4),
        ])
        style()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func style() {
        layer?.backgroundColor = (isOn ? accent.withAlphaComponent(0.5) : NSColor.white.withAlphaComponent(hovering ? 0.15 : 0.06)).cgColor
        layer?.borderColor = (isOn ? accent.withAlphaComponent(0.95) : NSColor.white.withAlphaComponent(hovering ? 0.3 : 0.12)).cgColor
        layer?.shadowColor = accent.cgColor
        layer?.shadowOpacity = isOn ? 0.55 : 0
        layer?.shadowRadius = 10
        let ink = NSColor.white.withAlphaComponent(isOn || hovering ? 1 : 0.7)
        icon.contentTintColor = ink
        text.textColor = ink
    }
}

// MARK: - Dictation (Apple's speech recognition, runs on this Mac; needs macOS 26)

enum DictationError: Error { case noPermission, noMicrophone, noLanguage }

#if compiler(>=6.2)   // older developer tools do not know this speech recogniser
/// Turns microphone buffers into the format the recogniser wants. Used only from the audio thread.
@available(macOS 26.0, *)
final class AudioFeed: @unchecked Sendable {
    private let format: AVAudioFormat
    private let out: AsyncStream<AnalyzerInput>.Continuation
    private let level: @Sendable (Float) -> Void
    private var converter: AVAudioConverter?

    init(format: AVAudioFormat, out: AsyncStream<AnalyzerInput>.Continuation, level: @escaping @Sendable (Float) -> Void) {
        self.format = format; self.out = out; self.level = level
    }

    func push(_ buffer: AVAudioPCMBuffer) {
        if let ch = buffer.floatChannelData?[0], buffer.frameLength > 0 {
            var sum: Float = 0
            for i in 0..<Int(buffer.frameLength) { let s = ch[i * buffer.stride]; sum += s * s }
            let db = 10 * log10(max(sum / Float(buffer.frameLength), 1e-9))
            level(min(max((db + 52) / 40, 0), 1))                  // quiet room = 0, clear speech = about 1
        }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            converter?.primeMethod = .none
        }
        let room = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 64
        guard let converter, let ready = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: room) else { return }
        var given = false
        var error: NSError?
        converter.convert(to: ready, error: &error) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return buffer
        }
        if error == nil && ready.frameLength > 0 { out.yield(AnalyzerInput(buffer: ready)) }
    }

    func end() { out.finish() }

    /// Lives here, away from the main thread's code, because the tap is called on the audio thread
    func listen(to node: AVAudioInputNode) {
        node.installTap(onBus: 0, bufferSize: 1024, format: node.outputFormat(forBus: 0)) { [self] buffer, _ in push(buffer) }
    }
}

@available(macOS 26.0, *)
@MainActor
final class Dictation {
    /// All the words so far: the settled part, then the part that may still change
    var onText: (String, String) -> Void = { _, _ in }
    var onLevel: (Float) -> Void = { _ in }
    var onDownload: () -> Void = {}
    /// The microphone went away and no other one took over
    var onInterrupted: () -> Void = {}

    private var engine: AVAudioEngine?
    private var feed: AudioFeed?
    private var analyzer: SpeechAnalyzer?
    private var reader: Task<Void, Error>?
    private var watcher: NSObjectProtocol?

    /// Returns once the microphone is live. Words then arrive through onText.
    func start() async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw DictationError.noPermission }
        try Task.checkCancellation()
        let feed = try await prepare()
        try Task.checkCancellation()

        let engine = AVAudioEngine()
        self.engine = engine
        try openMicrophone(engine, feed)
        // Switching microphones (AirPods in or out) stops the engine: carry on with the new one
        watcher = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let engine = self.engine, let feed = self.feed else { return }
                do { try self.openMicrophone(engine, feed) } catch { self.onInterrupted() }
            }
        }
    }

    private func openMicrophone(_ engine: AVAudioEngine, _ feed: AudioFeed) throws {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw DictationError.noMicrophone }
        feed.listen(to: engine.inputNode)
        engine.prepare()
        try engine.start()
    }

    /// Everything except the microphone
    func prepare() async throws -> AudioFeed {
        var found = await SpeechTranscriber.supportedLocale(equivalentTo: .current)
        if found == nil { found = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en_US")) }
        guard let locale = found else { throw DictationError.noLanguage }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            onDownload()                                           // only the first time
            try await request.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw DictationError.noLanguage }
        let (stream, out) = AsyncStream<AnalyzerInput>.makeStream()
        let feed = AudioFeed(format: format, out: out) { [weak self] v in
            DispatchQueue.main.async { self?.onLevel(v) }
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.feed = feed
        self.analyzer = analyzer
        reader = Task { [weak self] in
            var settled = ""
            for try await result in transcriber.results {
                let words = String(result.text.characters)
                if result.isFinal { settled += words }
                self?.onText(settled, result.isFinal ? "" : words)
            }
        }
        try await analyzer.start(inputSequence: stream)
        return feed
    }

    /// Switches the microphone off, then waits for the last words to settle
    func finish() async {
        closeMicrophone()
        feed?.end()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        _ = await reader?.result
    }

    func cancel() async {
        closeMicrophone()
        feed?.end()
        reader?.cancel()
        await analyzer?.cancelAndFinishNow()
    }

    private func closeMicrophone() {
        if let w = watcher { NotificationCenter.default.removeObserver(w); watcher = nil }
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }
}
#endif

/// The sound wave shown while Prism is listening
final class WaveView: NSView {
    var color: NSColor = .white
    private var target: CGFloat = 0, current: CGFloat = 0
    private var bars: [CGFloat] = []
    private var timer: Timer?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    func feed(_ v: Float) { target = CGFloat(v) }
    func run(_ on: Bool) {
        timer?.invalidate(); timer = nil
        isHidden = !on
        target = 0; current = 0; bars = []
        guard on else { return }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    private func step() {
        current += (target - current) * 0.45
        bars.append(current)
        let fits = Int(bounds.width / 5)
        if bars.count > fits { bars.removeFirst(bars.count - fits) }
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        let fits = Int(bounds.width / 5)
        for i in 0..<fits {                                        // newest sound on the right
            let j = bars.count - fits + i
            let v = j >= 0 ? bars[j] : 0
            let h = max(3, v * bounds.height)
            color.withAlphaComponent(0.25 + 0.7 * min(v * 1.5, 1)).setFill()
            NSBezierPath(roundedRect: NSRect(x: CGFloat(i) * 5, y: (bounds.height - h) / 2, width: 3, height: h), xRadius: 1.5, yRadius: 1.5).fill()
        }
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextViewDelegate {
    var window: WidgetWindow!
    var input: NSTextView!
    var output: NSTextView!
    var placeholder: NSTextField!
    var headline: NSTextField!
    var note: NSButton!
    var rim: RimView!
    var theme: ThemeView!
    var bar: BarView!
    var resultCard: BarView!
    var send: RoundButton!
    var chips: [ModeChip] = []
    var spinner: NSProgressIndicator!
    var statusItem: NSStatusItem!
    var hotKeyRef: EventHotKeyRef?
    var accent = fallbackAccent
    var busy = false
    // Voice
    enum Voice { case off, starting, listening, finishing }
    var voice = Voice.off
    var mic: RoundButton!
    var wave: WaveView!
    var dictation: AnyObject?
    var voiceTask: Task<Void, Never>?
    var voiceRange = NSRange()                                     // where the live words sit in the box
    var voiceStart = 0
    var voiceOriginal = "", voiceWords = ""
    var silence: Timer?
    var escape: Any?
    var compactHeight: CGFloat = 304
    var cardOn: [NSLayoutConstraint] = []
    var cardOff: [NSLayoutConstraint] = []
    var contentView: NSView!
    let defaults = UserDefaults.standard

    var mode: Int {
        get { min(max(defaults.integer(forKey: "mode"), 0), modes.count - 1) }
        set { defaults.set(newValue, forKey: "mode") }
    }
    var keepOnTop: Bool {
        get { defaults.bool(forKey: "keepOnTop") }
        set { defaults.set(newValue, forKey: "keepOnTop") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildWindow()
        buildStatusMenu()
        registerHotKey()
        refreshAccent()
        applyMode(animated: false)
        applyLevel(focused: false)
        let last = defaults.string(forKey: "lastResult") ?? ""
        output.string = last
        setResult(false, animate: false)
        updateNote()
        window.orderFront(nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refreshAccent),
                                                          name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        // Open at login: switched on once by default (you can turn it off from the wand icon)
        if #available(macOS 13.0, *), !defaults.bool(forKey: "loginSetOnce") {
            defaults.set(true, forKey: "loginSetOnce")
            try? SMAppService.mainApp.register()
            rebuildMenu()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        summon(); return true
    }

    @objc func refreshAccent() {
        accent = wallpaperAccent()
        rim.tint(accent)
        bar.tint(accent, strength: 1)
        resultCard.tint(accent, strength: 0.45)
        send.fill = accent.withAlphaComponent(0.9)
        input.insertionPointColor = accent
        for c in chips { c.accent = accent }
        theme.accent = accent
    }

    // MARK: Glass and layout

    func makeGlass() -> NSView {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView()
            g.cornerRadius = 28
            g.tintColor = NSColor.black.withAlphaComponent(0.30)
            return g
        }
        #endif
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerRadius = 28
        v.layer?.masksToBounds = true
        return v
    }

    func label(_ s: String, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = .systemFont(ofSize: size, weight: weight)
        l.textColor = NSColor.white.withAlphaComponent(alpha)
        return l
    }

    func textArea(editable: Bool) -> (NSScrollView, NSTextView) {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        let tv = scroll.documentView as! NSTextView
        tv.textColor = .white
        tv.isRichText = false
        tv.allowsUndo = editable
        tv.isEditable = editable
        tv.isSelectable = true
        tv.drawsBackground = false
        return (scroll, tv)
    }

    func buildWindow() {
        window = WidgetWindow(contentRect: NSRect(x: 0, y: 0, width: 470, height: 640),
                              styleMask: [.titled, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(b)?.isHidden = true
        }
        window.isMovableByWindowBackground = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.minSize = NSSize(width: 420, height: compactHeight)
        window.delegate = self
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]

        let root = NSView()
        root.wantsLayer = true
        root.layer?.cornerRadius = 28
        root.layer?.masksToBounds = true
        window.contentView = root

        let glass = makeGlass()
        theme = ThemeView(frame: .zero)
        let content = NSView()
        rim = RimView(frame: .zero)
        for v in [glass, theme!, content, rim!] {
            v.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(v)
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: root.topAnchor), v.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                v.leadingAnchor.constraint(equalTo: root.leadingAnchor), v.trailingAnchor.constraint(equalTo: root.trailingAnchor)])
        }

        // Header: ✦ Prism  ·  the current mode
        let logo = NSImageView(image: NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)!
            .withSymbolConfiguration(.init(pointSize: 13, weight: .semibold))!)
        logo.contentTintColor = .white
        let brand = label("Prism", size: 14, weight: .semibold, alpha: 0.95)

        headline = label(modes[0].question, size: 25, weight: .regular, alpha: 0.96)
        headline.alignment = .center
        headline.lineBreakMode = .byTruncatingTail

        // Input bar
        bar = BarView(radius: 18)
        let (inScroll, inView) = textArea(editable: true)
        input = inView
        input.font = .systemFont(ofSize: 15)
        input.textContainerInset = NSSize(width: 4, height: 6)
        input.delegate = self
        input.string = defaults.string(forKey: "lastInput") ?? ""
        placeholder = PassThroughLabel(labelWithString: modes[0].placeholder)
        placeholder.font = .systemFont(ofSize: 15)
        placeholder.textColor = NSColor.white.withAlphaComponent(0.45)
        placeholder.lineBreakMode = .byTruncatingTail
        placeholder.isHidden = !input.string.isEmpty
        let plus = RoundButton(symbol: "plus", label: "New idea", size: 30, filled: false, target: self, action: #selector(clearInput))
        send = RoundButton(symbol: "arrow.up", label: "Refine (⌘↩)", size: 34, filled: true, target: self, action: #selector(engineer))
        send.keyEquivalent = "\r"
        send.keyEquivalentModifierMask = [.command]
        spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.appearance = NSAppearance(named: .darkAqua)
        let shortcut = label("⌘↩", size: 11, weight: .medium, alpha: 0.5)
        mic = RoundButton(symbol: "mic", label: "Speak your idea (⌘D)", size: 30, filled: false, target: self, action: #selector(micTapped))
        mic.keyEquivalent = "d"
        mic.keyEquivalentModifierMask = [.command]
        mic.isHidden = true
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) { mic.isHidden = false }
        #endif
        wave = WaveView()
        wave.isHidden = true
        for v in [inScroll, placeholder!, plus, send!, spinner!, shortcut, mic!, wave!] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            bar.addSubview(v)
        }

        // Task chips
        let chipStack = NSStackView()
        chipStack.orientation = .horizontal
        chipStack.spacing = 7
        chipStack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 18)
        for (i, m) in modes.enumerated() {
            let c = ModeChip(index: i, mode: m, target: self, action: #selector(chipTapped(_:)))
            c.isOn = i == mode
            c.widthAnchor.constraint(equalToConstant: 66).isActive = true
            chips.append(c)
            chipStack.addArrangedSubview(c)
        }
        let chipRow = ChipScroller()
        chipRow.drawsBackground = false
        chipRow.hasHorizontalScroller = false
        chipRow.hasVerticalScroller = false
        chipRow.horizontalScrollElasticity = .allowed
        chipRow.verticalScrollElasticity = .none
        chipStack.translatesAutoresizingMaskIntoConstraints = false
        chipRow.documentView = chipStack
        NSLayoutConstraint.activate([
            chipRow.heightAnchor.constraint(equalToConstant: 54),
            chipStack.topAnchor.constraint(equalTo: chipRow.contentView.topAnchor, constant: 1),
            chipStack.leadingAnchor.constraint(equalTo: chipRow.contentView.leadingAnchor),
            chipStack.heightAnchor.constraint(equalToConstant: 52),
        ])

        note = NSButton(title: "", target: self, action: #selector(noteTapped))
        note.isBordered = false
        note.imagePosition = .imageLeading
        note.imageHugsTitle = true

        // Result card
        resultCard = BarView(radius: 18)
        let (outScroll, outView) = textArea(editable: false)
        output = outView
        output.font = .systemFont(ofSize: 13)
        output.textContainerInset = NSSize(width: 6, height: 8)
        let resultTitle = label("YOUR PROMPT", size: 10.5, weight: .semibold, alpha: 0.55)
        let copy = RoundButton(symbol: "doc.on.doc", label: "Copy prompt", size: 28, filled: false, target: self, action: #selector(copyResult))
        copy.fill = NSColor.white.withAlphaComponent(0.10)
        let clearAll = PillButton(title: "Clear", symbol: "xmark", target: self, action: #selector(clearInput))
        for v in [outScroll, resultTitle, copy, clearAll] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            resultCard.addSubview(v)
        }

        for v in [logo, brand, headline!, bar!, chipRow, note!, resultCard!] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }

        let pad: CGFloat = 22
        NSLayoutConstraint.activate([
            logo.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            logo.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: pad),
            brand.centerYAnchor.constraint(equalTo: logo.centerYAnchor),
            brand.leadingAnchor.constraint(equalTo: logo.trailingAnchor, constant: 6),

            headline.topAnchor.constraint(equalTo: logo.bottomAnchor, constant: 16),
            headline.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: pad),
            headline.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -pad),

            bar.topAnchor.constraint(equalTo: headline.bottomAnchor, constant: 16),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: pad),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -pad),
            bar.heightAnchor.constraint(equalToConstant: 104),
            inScroll.topAnchor.constraint(equalTo: bar.topAnchor, constant: 10),
            inScroll.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 12),
            inScroll.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -12),
            inScroll.bottomAnchor.constraint(equalTo: send.topAnchor, constant: -4),
            placeholder.topAnchor.constraint(equalTo: bar.topAnchor, constant: 16),
            placeholder.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 21),
            placeholder.trailingAnchor.constraint(lessThanOrEqualTo: bar.trailingAnchor, constant: -16),
            plus.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 10),
            plus.centerYAnchor.constraint(equalTo: send.centerYAnchor),
            send.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -10),
            send.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: -10),
            spinner.centerXAnchor.constraint(equalTo: send.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: send.centerYAnchor),
            shortcut.trailingAnchor.constraint(equalTo: send.leadingAnchor, constant: -8),
            shortcut.centerYAnchor.constraint(equalTo: send.centerYAnchor),
            mic.trailingAnchor.constraint(equalTo: shortcut.leadingAnchor, constant: -8),
            mic.centerYAnchor.constraint(equalTo: send.centerYAnchor),
            wave.leadingAnchor.constraint(equalTo: plus.trailingAnchor, constant: 8),
            wave.trailingAnchor.constraint(equalTo: mic.leadingAnchor, constant: -10),
            wave.centerYAnchor.constraint(equalTo: send.centerYAnchor),
            wave.heightAnchor.constraint(equalToConstant: 24),

            chipRow.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 12),
            chipRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: pad),
            chipRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -pad),

            note.topAnchor.constraint(equalTo: chipRow.bottomAnchor, constant: 10),
            note.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            note.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor, constant: -2 * pad),
            note.heightAnchor.constraint(equalToConstant: 18),


            resultCard.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: pad),
            resultCard.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -pad),

            resultTitle.topAnchor.constraint(equalTo: resultCard.topAnchor, constant: 14),
            resultTitle.leadingAnchor.constraint(equalTo: resultCard.leadingAnchor, constant: 16),
            copy.centerYAnchor.constraint(equalTo: resultTitle.centerYAnchor),
            clearAll.centerYAnchor.constraint(equalTo: resultTitle.centerYAnchor),
            clearAll.trailingAnchor.constraint(equalTo: resultCard.trailingAnchor, constant: -10),
            copy.trailingAnchor.constraint(equalTo: clearAll.leadingAnchor, constant: -8),
            outScroll.topAnchor.constraint(equalTo: copy.bottomAnchor, constant: 4),
            outScroll.leadingAnchor.constraint(equalTo: resultCard.leadingAnchor, constant: 8),
            outScroll.trailingAnchor.constraint(equalTo: resultCard.trailingAnchor, constant: -8),
            outScroll.bottomAnchor.constraint(equalTo: resultCard.bottomAnchor, constant: -8),
        ])

        cardOn = [resultCard.topAnchor.constraint(equalTo: note.bottomAnchor, constant: 10),
                  resultCard.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -pad)]
        cardOff = [note.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18)]
        contentView = content

        if !window.setFrameUsingName("PrismWidget4"), let screen = NSScreen.main {
            let f = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: f.maxX - 500, y: f.maxY - 660))
        }
        window.setFrameAutosaveName("PrismWidget4")
    }

    // MARK: Modes

    @objc func chipTapped(_ sender: ModeChip) {
        mode = sender.tag
        applyMode(animated: true)
    }

    func applyMode(animated: Bool) {
        let m = modes[mode]
        for c in chips { c.isOn = c.tag == mode }
        if chips.indices.contains(mode) { chips[mode].scrollToVisible(chips[mode].bounds.insetBy(dx: -20, dy: 0)) }
        theme.show(mode, animated: animated)
        if !busy && voice == .off && resultCard.isHidden { headline.stringValue = m.question }
        placeholder.stringValue = m.placeholder
        if animated {
            let t = CATransition()
            t.type = .fade
            t.duration = 0.3
            headline.wantsLayer = true
            headline.layer?.add(t, forKey: "fade")
        }
    }

    // MARK: Note line

    func setNote(_ text: String, symbol: String? = nil, color: NSColor? = nil) {
        let c = color ?? NSColor.white.withAlphaComponent(0.6)
        note.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold)) }
        note.contentTintColor = c
        note.attributedTitle = NSAttributedString(string: " " + text, attributes: [
            .foregroundColor: c, .font: NSFont.systemFont(ofSize: 11.5, weight: .medium)])
    }

    func updateNote() {
        if !KeyStore.exists {
            setNote("Add your free Gemini key to start", symbol: "key.fill", color: accent)
        } else if output.string.isEmpty {
            setNote("Pick a type, type your idea, press ⌘↩")
        } else {
            setNote(resultCard.isHidden ? "Show last prompt" : "Hide prompt", symbol: resultCard.isHidden ? "chevron.down" : "chevron.up")
        }
    }

    @objc func noteTapped() {
        if !KeyStore.exists { askForKey(); return }
        if !output.string.isEmpty { setResult(resultCard.isHidden, animate: true); updateNote() }
    }

    // MARK: Show / hide the result

    func setResult(_ open: Bool, animate: Bool) {
        resultCard.isHidden = !open
        NSLayoutConstraint.deactivate(open ? cardOff : cardOn)
        NSLayoutConstraint.activate(open ? cardOn : cardOff)
        if !open {                                   // exactly as tall as what's on it
            contentView.layoutSubtreeIfNeeded()
            compactHeight = ceil(contentView.fittingSize.height)
            window.minSize = NSSize(width: 420, height: compactHeight)
        }
        let openHeight = max(CGFloat(defaults.double(forKey: "openHeight")), 640)
        let h = open ? openHeight : compactHeight
        window.maxSize = NSSize(width: 4000, height: open ? 4000 : compactHeight)
        var f = window.frame
        f.origin.y += f.height - h
        f.size.height = h
        window.setFrame(f, display: true, animate: animate)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        if !resultCard.isHidden { defaults.set(Double(window.frame.height), forKey: "openHeight") }
    }

    // Animations only run while you can actually see the widget
    func windowDidChangeOcclusionState(_ notification: Notification) {
        theme.setPaused(!window.occlusionState.contains(.visible))
    }

    // MARK: Desktop level / on top

    func applyLevel(focused: Bool) {
        window.level = (keepOnTop || focused) ? .floating
            : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
    }

    func windowDidResignKey(_ notification: Notification) { applyLevel(focused: false) }

    @objc func summon() {
        if window.isKeyWindow && NSApp.isActive {
            applyLevel(focused: false)
            NSApp.deactivate()
            return
        }
        applyLevel(focused: true)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(input)
        if voice == .off { input.selectAll(nil) }
    }

    // MARK: Actions

    @objc func clearInput() {
        cancelVoice()
        input.string = ""
        output.string = ""
        defaults.set("", forKey: "lastResult")
        placeholder.isHidden = false
        defaults.set("", forKey: "lastInput")
        headline.stringValue = modes[mode].question
        setResult(false, animate: true)
        updateNote()
        window.makeFirstResponder(input)
    }

    func textDidBeginEditing(_ notification: Notification) { bar.glow(true, color: accent) }
    func textDidEndEditing(_ notification: Notification) { if voice == .off { bar.glow(false, color: accent) } }

    func textDidChange(_ notification: Notification) {
        placeholder.isHidden = !input.string.isEmpty
        defaults.set(input.string, forKey: "lastInput")
    }

    @objc func copyResult() {
        guard !output.string.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(output.string, forType: .string)
        setNote("Copied — paste it anywhere", symbol: "checkmark.circle.fill", color: NSColor(srgbRed: 0.45, green: 0.9, blue: 0.6, alpha: 1))
    }

    @objc func engineer() {
        guard !busy else { return }
        if voice == .listening { finishVoice { [weak self] in self?.engineer() }; return }
        guard voice == .off else { return }
        let rough = input.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rough.isEmpty else { shake(); window.makeFirstResponder(input); return }
        guard let key = KeyStore.get() else { askForKey(); return }
        busy = true
        send.isHidden = true
        spinner.startAnimation(nil)
        headline.stringValue = "Shaping your prompt…"
        setNote("Gemini is writing…", symbol: "sparkles", color: accent)
        askGemini(rough, mode: mode, key: key) { [weak self] result in
            guard let self else { return }
            self.busy = false
            self.spinner.stopAnimation(nil)
            self.send.isHidden = false
            switch result {
            case .success(let r):
                self.headline.stringValue = "Here's your prompt"
                self.output.string = withSkill(r.text, mode: self.mode)
                self.output.scrollToBeginningOfDocument(nil)
                self.defaults.set(r.text, forKey: "lastResult")
                self.setResult(true, animate: true)
                self.copyResult()
            case .failure(.badKey):
                self.headline.stringValue = modes[self.mode].question
                self.setNote("Gemini didn't accept the key — tap to change it", symbol: "key.fill", color: NSColor.systemOrange)
            case .failure(.busy):
                self.headline.stringValue = modes[self.mode].question
                self.setNote("Free limit reached for a moment — try again in a minute", symbol: "hourglass", color: NSColor.systemOrange)
            case .failure(.other(let message)):
                self.headline.stringValue = modes[self.mode].question
                self.setNote(message, symbol: "exclamationmark.triangle.fill", color: NSColor.systemOrange)
            }
        }
    }

    /// Little side-to-side shake when you send an empty box
    func shake() {
        let a = CAKeyframeAnimation(keyPath: "transform.translation.x")
        a.values = [0, -8, 8, -6, 6, -3, 3, 0]
        a.duration = 0.4
        bar.layer?.add(a, forKey: "shake")
    }

    // MARK: Voice

    @MainActor @objc func micTapped() {
        switch voice {
        case .off: startVoice()
        case .starting: cancelVoice()
        case .listening: finishVoice()
        case .finishing: break
        }
    }

    @MainActor func startVoice() {
        #if compiler(>=6.2)
        guard #available(macOS 26.0, *), voice == .off, !busy else { return }
        let d = Dictation()
        dictation = d
        voice = .starting
        voiceRange = input.selectedRange()
        voiceOriginal = (input.string as NSString).substring(with: voiceRange)
        voiceStart = voiceRange.location
        voiceWords = ""
        input.isEditable = false                                   // the words have the box to themselves until you stop
        showVoice()
        setNote("Getting the microphone ready…", symbol: "mic.fill", color: accent)
        d.onText = { [weak self, weak d] settled, guess in
            guard let self, let d, self.dictation === d else { return }
            self.showWords(settled, guess)
        }
        d.onLevel = { [weak self] v in self?.wave.feed(v) }
        d.onDownload = { [weak self] in
            self?.setNote("Getting Apple's speech model, first time only…", symbol: "arrow.down.circle", color: self?.accent)
        }
        d.onInterrupted = { [weak self] in self?.finishVoice() }
        voiceTask = Task { @MainActor [weak self] in
            do {
                try await d.start()
                guard let self, self.dictation === d else { await d.cancel(); return }
                self.voice = .listening
                self.showVoice()
                self.setNote("Speak now. Click ■ or press Esc when you're done", symbol: "mic.fill", color: self.accent)
                self.waitForSilence()
            } catch {
                await d.cancel()
                guard let self, self.dictation === d else { return }
                self.endVoice(keep: false)
                switch error {
                case DictationError.noPermission:
                    self.setNote("Allow Prism in System Settings › Privacy › Microphone", symbol: "mic.slash.fill", color: .systemOrange)
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                case DictationError.noMicrophone:
                    self.setNote("No microphone found", symbol: "mic.slash.fill", color: .systemOrange)
                case DictationError.noLanguage:
                    self.setNote("Voice isn't available on this Mac", symbol: "mic.slash.fill", color: .systemOrange)
                default:
                    self.setNote("Voice didn't start. Try again", symbol: "mic.slash.fill", color: .systemOrange)
                }
            }
        }
        #endif
    }

    func finishVoice(then next: (() -> Void)? = nil) {
        #if compiler(>=6.2)
        guard #available(macOS 26.0, *), voice == .listening, let d = dictation as? Dictation else { return }
        voice = .finishing
        silence?.invalidate()
        showVoice()
        Task { @MainActor [weak self] in
            await d.finish()
            guard let self, self.dictation === d else { return }
            let heard = !self.voiceWords.isEmpty
            self.endVoice(keep: true)
            if heard { self.updateNote() } else { self.setNote("Didn't catch any words. Try again", symbol: "mic.slash.fill", color: .systemOrange) }
            if heard { next?() }
        }
        #endif
    }

    /// Stops at once and puts the box back as it was
    func cancelVoice() {
        #if compiler(>=6.2)
        guard #available(macOS 26.0, *), voice != .off, let d = dictation as? Dictation else { return }
        voiceTask?.cancel()
        endVoice(keep: false)
        updateNote()
        Task { await d.cancel() }
        #endif
    }

    /// Puts the box back, then adds the words as one normal edit
    func endVoice(keep: Bool) {
        let words = voiceWords
        silence?.invalidate(); silence = nil
        input.textStorage?.replaceCharacters(in: voiceRange, with: styled(voiceOriginal, alpha: 1))
        voice = .off
        dictation = nil
        voiceTask = nil
        input.isEditable = true
        let place = NSRange(location: voiceStart, length: (voiceOriginal as NSString).length)
        input.setSelectedRange(place)
        if keep && !words.isEmpty { input.insertText(words, replacementRange: place) }
        placeholder.isHidden = !input.string.isEmpty
        showVoice()
        window.makeFirstResponder(input)
    }

    func styled(_ s: String, alpha: CGFloat) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.foregroundColor: NSColor.white.withAlphaComponent(alpha), .font: NSFont.systemFont(ofSize: 15)])
    }

    /// Live words: settled ones in white, ones that may still change dimmed
    func showWords(_ settled: String, _ guess: String) {
        guard voice == .listening || voice == .finishing || voice == .starting, let store = input.textStorage else { return }
        let lead = String((settled + guess).drop { $0.isWhitespace })
        guard !lead.isEmpty else { return }
        let all = store.string as NSString
        let end = voiceRange.location + voiceRange.length
        let gap = voiceStart > 0 && !isSpace(all.character(at: voiceStart - 1)) ? " " : ""
        let tail = end < all.length && !isSpace(all.character(at: end)) ? " " : ""
        let words = gap + lead + tail
        if words != voiceWords, voice == .listening { waitForSilence() }
        voiceWords = words
        let text = NSMutableAttributedString(attributedString: styled(words, alpha: 1))
        let dim = min((guess as NSString).length, (lead as NSString).length)
        text.addAttribute(.foregroundColor, value: NSColor.white.withAlphaComponent(0.55),
                          range: NSRange(location: text.length - (tail as NSString).length - dim, length: dim))
        store.replaceCharacters(in: voiceRange, with: text)
        voiceRange = NSRange(location: voiceStart, length: text.length)
        placeholder.isHidden = true
        input.scrollRangeToVisible(NSRange(location: voiceStart + text.length, length: 0))
    }

    func isSpace(_ c: unichar) -> Bool { Unicode.Scalar(c).map { CharacterSet.whitespacesAndNewlines.contains($0) } ?? false }

    /// Never leaves the microphone on by accident: a minute without words switches it off
    func waitForSilence() {
        silence?.invalidate()
        silence = Timer.scheduledTimer(withTimeInterval: 60, repeats: false) { [weak self] _ in self?.finishVoice() }
    }

    func showVoice() {
        let on = voice != .off
        mic.image = NSImage(systemSymbolName: on ? "stop.fill" : "mic", accessibilityDescription: on ? "Stop" : "Speak")?
            .withSymbolConfiguration(.init(pointSize: on ? 11 : 14, weight: on ? .bold : .regular))
        mic.toolTip = on ? "Stop (Esc)" : "Speak your idea (⌘D)"
        mic.fill = on ? accent.withAlphaComponent(0.9) : .clear
        if voice == .listening { wave.color = accent; wave.run(true) } else { wave.run(false) }
        bar.glow(on || window.firstResponder === input, color: accent)
        switch voice {
        case .off: headline.stringValue = resultCard.isHidden ? modes[mode].question : "Here's your prompt"
        case .starting: headline.stringValue = "One moment…"
        case .listening, .finishing: headline.stringValue = "Listening…"
        }
        if on && escape == nil {
            escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
                guard e.keyCode == UInt16(kVK_Escape), let self else { return e }
                if self.voice == .starting { self.cancelVoice() } else { self.finishVoice() }
                return nil
            }
        } else if !on, let e = escape {
            NSEvent.removeMonitor(e); escape = nil
        }
    }

    // MARK: Gemini key

    @objc func askForKey() {
        applyLevel(focused: true)
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Add your free Gemini key"
        alert.informativeText = "1. Click “Get a free key” and sign in with your Google account.\n2. Click “Create API key”, then copy it.\n3. Paste it below.\n\nIt's stored only in your Mac's Keychain."
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        field.placeholderString = "Paste your key here"
        alert.accessoryView = field
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Get a free key")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        while true {
            let r = alert.runModal()
            if r == .alertSecondButtonReturn {
                NSWorkspace.shared.open(URL(string: "https://aistudio.google.com/apikey")!)
                continue
            }
            if r == .alertFirstButtonReturn {
                let v = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                if !v.isEmpty { KeyStore.set(v) }
            }
            break
        }
        updateNote()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(input)
    }

    // MARK: Menu bar

    func buildStatusMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: "Prism")
        rebuildMenu()
    }

    func rebuildMenu() {
        let m = NSMenu()
        m.addItem(withTitle: "Show Prism   ⌃⌥P", action: #selector(summon), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Keep on top of other windows", action: #selector(toggleTop), keyEquivalent: "").state = keepOnTop ? .on : .off
        if #available(macOS 13.0, *) {
            m.addItem(withTitle: "Open at login", action: #selector(toggleLogin), keyEquivalent: "").state =
                SMAppService.mainApp.status == .enabled ? .on : .off
        }
        m.addItem(withTitle: "Match wallpaper colour again", action: #selector(refreshAccent), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Change Gemini key…", action: #selector(askForKey), keyEquivalent: "")
        m.addItem(withTitle: "Remove Gemini key", action: #selector(removeKey), keyEquivalent: "")
        m.addItem(.separator())
        m.addItem(withTitle: "Quit Prism", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for item in m.items where item.action != #selector(NSApplication.terminate(_:)) { item.target = self }
        statusItem.menu = m
    }

    @objc func toggleTop() { keepOnTop.toggle(); applyLevel(focused: window.isKeyWindow); rebuildMenu() }
    @objc func removeKey() { KeyStore.set(nil); updateNote() }

    @objc func toggleLogin() {
        if #available(macOS 13.0, *) {
            do {
                if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
                else { try SMAppService.mainApp.register() }
            } catch { NSSound.beep() }
            rebuildMenu()
        }
    }

    // MARK: Global shortcut ⌃⌥P

    func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ -> OSStatus in
            DispatchQueue.main.async { (NSApp.delegate as? AppDelegate)?.summon() }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x5052534D), id: 1)
        RegisterEventHotKey(UInt32(kVK_ANSI_P), UInt32(controlKey | optionKey), id,
                            GetApplicationEventTarget(), 0, &hotKeyRef)
    }
}

let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate
app.setActivationPolicy(.accessory)
app.run()
