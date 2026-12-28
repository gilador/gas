# OpenAI token renewal: plan

Spec: [2026-12-28-openai-token-renewal-design.md](../specs/2026-12-28-openai-token-renewal-design.md)

1. `UsageCore`: tests, then `CodexRenewer`, `renewSignIn` and the provider change
2. `UsageEngine`: setting, fixed message, Windows renewer, protocol fixtures
3. Mac: setting and renewer
4. Windows: setting row and its tests
5. What's new, README, protocol doc, ADR 0034
6. `ci` and `e2e` workflows on the branch
7. Owner: one real renewal on the Mac and on the PC, when a Codex token has expired
