import Foundation
import OREAgent

/// ORE_CODEX_SERVICE_TIER chooses Codex's speed tier ("priority" is the Fast tier); unset or empty leaves the account default.
@MainActor
func codexTierTests() {
    check("codex: no service tier unless asked", CodexConfig.fromEnvironment([:]).serviceTier == nil)
    check("codex: an empty ORE_CODEX_SERVICE_TIER is ignored", CodexConfig.fromEnvironment(["ORE_CODEX_SERVICE_TIER": ""]).serviceTier == nil)
    check("codex: ORE_CODEX_SERVICE_TIER=priority selects the Fast tier",
          CodexConfig.fromEnvironment(["ORE_CODEX_SERVICE_TIER": "priority"]).serviceTier == "priority")
    check("codex: the model and effort defaults are unchanged",
          CodexConfig.fromEnvironment([:]).model == "gpt-6.2-sol" && CodexConfig.fromEnvironment([:]).reasoningEffort == "medium")
}
