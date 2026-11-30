import Foundation

// From the repo root: swiftc macos/CaseTransform.swift macos/tests/main.swift -o test-results/macos/case-tests
// Run: test-results/macos/case-tests tests/case-contract.json
struct Fixture: Decodable {
    let id: String
    let input: String
    let expected: [String: String]
}

struct Probe: Decodable {
    let input: String
    let macos_observed: [String: String]
}

struct Contract: Decodable {
    let cases: [Fixture]
    let unicode_probes: [Probe]
}

guard CommandLine.arguments.count == 2 else {
    fatalError("Pass the path to tests/case-contract.json")
}
let contract = try JSONDecoder().decode(Contract.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
guard !contract.cases.isEmpty else { fatalError("Empty case contract") }

var checks = 0
var failures = 0
func check(_ input: String, _ action: CaseAction, _ expected: String, _ id: String) {
    checks += 1
    let actual = transformCase(input, action)
    if !actual.utf8.elementsEqual(expected.utf8) {
        failures += 1
        print("FAIL \(id)/\(action.rawValue): expected \(expected.debugDescription), got \(actual.debugDescription)")
    }
}

for fixture in contract.cases {
    for action in CaseAction.allCases {
        guard let expected = fixture.expected[action.rawValue] else {
            fatalError("Missing expectation for \(fixture.id)/\(action.rawValue)")
        }
        check(fixture.input, action, expected, fixture.id)
    }
}
let baselineChecks = checks
let baselineFailures = failures
for probe in contract.unicode_probes {
    for action in [CaseAction.upper, .lower] {
        guard let expected = probe.macos_observed[action.rawValue] else {
            fatalError("Missing macOS observation")
        }
        check(probe.input, action, expected, "macOS probe \(probe.input)")
    }
}
print("Baseline: \(baselineChecks - baselineFailures)/\(baselineChecks); macOS observations: \(checks - baselineChecks - failures + baselineFailures)/\(checks - baselineChecks); failures: \(failures)")
exit(failures == 0 ? 0 : 1)
