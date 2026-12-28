// Lit le nom sur la photo de face. Entree: "code<TAB>url". Sortie: "code<TAB>gros texte<TAB>tout le texte".
import Foundation
import Vision
setvbuf(stdout, nil, _IOLBF, 0)
let lock = NSLock()
func one(_ line: String) {
    let p = line.components(separatedBy: "\t"); guard p.count > 1, let u = URL(string: p[1]) else { return }
    var r = URLRequest(url: u, timeoutInterval: 20); r.setValue("ProductApp - iOS - 1.0", forHTTPHeaderField: "User-Agent")
    var data: Data?; let s = DispatchSemaphore(value: 0)
    URLSession.shared.dataTask(with: r) { d, h, _ in if (h as? HTTPURLResponse)?.statusCode == 200 { data = d }; s.signal() }.resume()
    _ = s.wait(timeout: .now() + 25)
    var out = "\(p[0])\t!\t"
    if let data { autoreleasepool {
        let q = VNRecognizeTextRequest(); q.recognitionLevel = .accurate; q.usesLanguageCorrection = true; q.recognitionLanguages = ["fr-FR", "en-US"]
        try? VNImageRequestHandler(data: data).perform([q])
        let o = (q.results ?? []).compactMap { x in x.topCandidates(1).first.map { ($0.string.replacingOccurrences(of: "\t", with: " "), x.boundingBox, $0.confidence) } }
            .filter { $0.2 >= 0.4 && $0.0.filter(\.isLetter).count >= 3 }
        let top = o.map(\.1.height).max() ?? 0
        let big = o.filter { $0.1.height >= top * 0.45 }.prefix(5).sorted { $0.1.midY > $1.1.midY }.map(\.0).joined(separator: " ")
        out = "\(p[0])\t\(big.prefix(80))\t\(o.map(\.0).joined(separator: " ").prefix(200))"
    } }
    lock.lock(); print(out); lock.unlock()
}
// Fils dedies: Vision bloque son fil, et bloquait tout le pool de Swift Concurrency.
let lines = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8).split(separator: "\n").map(String.init)
DispatchQueue.concurrentPerform(iterations: 2) { k in for i in stride(from: k, to: lines.count, by: 2) { one(lines[i]) } }
