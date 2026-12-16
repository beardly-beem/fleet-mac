import Foundation

struct Options {
    var runs = 30
    var coldRuns = 10
    var repo: URL
    var out: URL

    init(_ arguments: [String]) {
        repo = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        out = repo.appending(path: "bench/results/web-baseline.json")
        var args = arguments.dropFirst().makeIterator()
        while let arg = args.next() {
            switch arg {
            case "--runs": runs = args.next().flatMap(Int.init) ?? runs
            case "--cold-runs": coldRuns = args.next().flatMap(Int.init) ?? coldRuns
            case "--out": out = URL(fileURLWithPath: args.next() ?? out.path)
            default: FileHandle.standardError.write(Data("ignoring unknown option \(arg)\n".utf8))
            }
        }
    }
}
