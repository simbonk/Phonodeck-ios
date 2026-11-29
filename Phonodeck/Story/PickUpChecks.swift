import Foundation

/// Deterministic checks for AI item-action parsing (`TurnRouter.parseItemAction`) and
/// compound-word grounding (`Continuity.grounded`), run at launch in debug builds and
/// included in every overnight report.
@MainActor
enum PickUpChecks {
    static private(set) var failures: [String] = []

    static func run() {
        var bad: [String] = []
        func check(_ ok: Bool, _ what: @autoclosure () -> String) {
            if !ok { bad.append(what()) }
        }

        // Compound-word grounding: the premise says "stool", the player says "barstool".
        let checks: [(String, String, Bool)] = [
            ("barstool", "I take a stool at the bar", true),
            ("barstools", "she watches as you lift the stools", true),
            ("stool", "a barstool by the window", true),
            ("umbrella", "a stool at the bar", false),
        ]
        for (thing, story, want) in checks where Continuity.grounded(thing, in: Continuity.wordSet(story)) != want {
            bad.append("grounded(\"\(thing)\") in \"\(story)\" should be \(want)")
        }

        // AI ItemAction parser checks against real prebuilt cast & room.
        if let speakeasy = PrebuiltWorlds.adventure(for: CuratedExperiences.speakeasy, player: PlayerDetails(name: "", age: 0, gender: "Male", interest: "Females")) {
            let takeWatch = TurnRouter.parseItemAction(#"{"action":"take","item":"silver pocket watch","recipient":""}"#, in: speakeasy)
            check(takeWatch.kind == .take && takeWatch.item == "silver pocket watch", "parseItemAction(take) failed: \(takeWatch)")

            let refused = TurnRouter.parseItemAction(#"{"action":"none","item":"","recipient":""}"#, in: speakeasy)
            check(refused.kind == .none && refused.item.isEmpty, "parseItemAction(none) failed: \(refused)")

            let handOver = TurnRouter.parseItemAction(#"{"action":"hand_over","item":"oilskin bag","recipient":"the bartender"}"#, in: speakeasy)
            check(handOver.kind == .handOver && handOver.item == "oilskin bag" && handOver.recipient == "Walter Pruitt",
                  "parseItemAction(hand_over by role) should resolve Walter Pruitt: \(handOver)")

            let putDown = TurnRouter.parseItemAction(#"{"action":"put_down","item":"empty glass","recipient":""}"#, in: speakeasy)
            check(putDown.kind == .putDown && putDown.item == "empty glass", "parseItemAction(put_down) failed: \(putDown)")

            let askBack = TurnRouter.parseItemAction(#"{"action":"ask_back","item":"oilskin bag","recipient":""}"#, in: speakeasy)
            check(askBack.kind == .askBack && askBack.item == "oilskin bag", "parseItemAction(ask_back) failed: \(askBack)")

            let needCheck = TurnRouter.parseItemAction(#"{"action":"need_check","item":"","recipient":""}"#, in: speakeasy)
            check(needCheck.kind == .needCheck, "parseItemAction(need_check) failed: \(needCheck)")
        }

        failures = bad
        for b in bad { print("PickUpChecks failed: " + b) }
    }
}
