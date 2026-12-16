import FleetAPI
import Foundation

/// What the app talks to and how it runs, from its launch arguments.
///
///   --board URL        the board server (default http://127.0.0.1:4317)
///   --fleet-root PATH  the folder the board server serves from, watched for changes and holding
///                      the server's token file (default ~/fleet)
///   --check NAME       run a headless check against a sandbox server, print the results, quit
struct AppConfig {
    var endpoint = BoardEndpoint.local
    /// `--board` was given, so it wins over the board address in Settings.
    var boardGiven = false
    var fleetRoot = FileManager.default.homeDirectoryForCurrentUser.appending(path: "fleet")
    var check: String?

    init(arguments: [String]) {
        var args = arguments.dropFirst().makeIterator()
        while let arg = args.next() {
            switch arg {
            case "--board": if let url = args.next().flatMap(URL.init(string:)) { endpoint.baseURL = url; boardGiven = true }
            case "--fleet-root": if let path = args.next() { fleetRoot = URL(fileURLWithPath: path) }
            case "--check": check = args.next()
            default: break
            }
        }
        endpoint.tokenFile = BoardEndpoint.tokenFile(in: fleetRoot)
    }
}
