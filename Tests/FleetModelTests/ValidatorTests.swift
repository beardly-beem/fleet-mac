import Foundation
import Testing

/// Runs the board's own Python card validator on the fixture cards, so the fixtures and the
/// server's rules cannot drift apart. Reads the validator from the fleet folder (FLEET_ROOT,
/// default ~/fleet). Python runs with -B so it writes no bytecode there.
@Suite(.enabled(if: FileManager.default.fileExists(atPath: validatorLib.appending(path: "fleetlib.py").path),
                "the fleet folder with lib/fleetlib.py is not on this Mac"))
struct ValidatorTests {
    @Test func fixtureCardsPassTheServerValidator() throws {
        let script = """
        import json, sys
        from pathlib import Path
        sys.path.insert(0, sys.argv[1])
        import fleetlib
        cards = sorted(Path(sys.argv[2]).glob("*.json"))
        print(json.dumps({p.name: fleetlib.validate_card(p) for p in cards}))
        """
        let python = Process()
        python.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        python.arguments = ["-B", "-I", "-c", script, validatorLib.path, Fixtures.root.appending(path: "cards").path]
        let out = Pipe()
        python.standardOutput = out
        try python.run()
        python.waitUntilExit()
        let results = try JSONDecoder().decode([String: [String]].self, from: out.fileHandleForReading.readDataToEndOfFile())
        #expect(python.terminationStatus == 0)
        #expect(results.count >= 13)
        for (name, problems) in results {
            #expect(problems.isEmpty, "\(name): \(problems)")
        }
    }
}

let validatorLib = URL(fileURLWithPath: ProcessInfo.processInfo.environment["FLEET_ROOT"]
    ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "fleet").path).appending(path: "lib")
