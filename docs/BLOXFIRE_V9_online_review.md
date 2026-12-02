# BLOXFIRE V9 online persistence — review branch

Branch: `zapia/bloxfire-v9-persistence-v2-20261202` (separate from `main`).
Base commit: `b35994ea87a2097f1118fbc10f4dcedbc008f7f0`.
Base `index.html` Git blob: `f3e51480acec7b894219397068b271511286ab47`; SHA-256 `3edba62c577cb27925924655e6c20f581469638367c03a3323869f68b62cf477`.

## What is staged

- `index.html`: applies the source-locked persistence patch to the original file only. The UI now calls account-scoped server RPCs; client-supplied prices, prizes and balance deltas are not authoritative. Existing account session/profile/state flow is retained.
- `supabase/migrations/20261202075100_minimal_authoritative_ops.sql`: new operations/config tables, account-scoped purchase/code/Pass/Roleta/equipment RPCs and server-only Pass state reader. All write RPCs are idempotent and authenticated; configuration/receipts are not directly available to API roles.
- `supabase/config/seed_source_derived_candidate.sql` and `published_v9_inactive_candidate.json`: exact known configuration candidates derived from the pinned original. Candidate rows are inserted with `is_active=false` and `ON CONFLICT DO NOTHING`.
- `supabase/tests/local_integration.sql`: synthetic fixtures only. Never targets real player data.
- `supabase/migrations/rollback_disable_v2.sql`: disables/revokes V2 without deleting player data.

## Source-derived values

Shop products: skins 1–4 at 400 diamonds each; Criminal Neon 117 at 600; Techwear bundle 129 for 100 diamonds; Azul Ártico bundle 123 for one Magic Cube; 100 Cube Fragments for one Magic Cube; Flag emote for 2,000 diamonds; Dab emote for 600; Pass Premium for 250 and 50 Pass levels for 400.

Roulette pool values, weights, free-once rules, 50-diamond price and 20-diamond full-duplicate compensation are transcribed from the V9 source. Partial bundles are completed with their missing parts rather than misclassified as full duplicates. The Firebase chance bonus is hidden in online play and not included in the candidate until server-side odds are migrated.

The Sakura key is not a fabricated numeric season: the source declares `BP_KEY='blox_pass_sakura_cb1_v9_reset'` and the stored reset marker `passReset:'2026-11-30'`. The server key is the existing reset marker `2026-11-30`. That identifies the current local Pass namespace without translating it into an unsupported season number. Pass state is loaded using the new authenticated `blox_my_pass_state_v2()` RPC. If an account has Pass progress only in the browser or a different season key, the online Pass purchase/claim is blocked and its local data is left intact; the patch does not promote untrusted client XP into server rewards.

Six embedded static code rewards are represented in inactive config only. The client patch honors existing local redeemed/pending records before calling the new RPC. It does not import or recreate any dynamic Firebase code, and does not add the old offline-only test code. Old local records cannot prove a comprehensive account-wide history, so activation needs a decision about whether historical static code redemptions can be replayed by players whose local storage was cleared.

## Explicitly not activated or deployed

- The migration has not been applied to Supabase production; config seeds are inactive.
- No player data, particularly founder account `00000001`, was queried or changed by this branch update.
- No changes are published to GitHub Pages; this is a non-main review branch only.
- Match rank/coin/pass-XP credits remain blocked online: the game currently decides results in browser code and multiplayer uses client broadcast. No server attestation source exists. No client-provided winner, delta, XP or prize is accepted by this patch. To restore match rewards safely, provide an authoritative match arbiter/attestation path; a server function that merely trusts `win=true` from the client is not sufficient.

## Validation boundary

Local verification: 28 Python static tests pass; five SQL files parse at the outer SQL grammar level using pglast; source hash is pinned. These checks do not execute PL/pgSQL or prove RPC integration. No PostgreSQL/Supabase local runtime, browser visual test or Android/APK test has run. Review and runtime validation must happen before any migration approval.

## Approval gates

1. Review this branch and approve application of the migration to the existing Supabase project. Separately approve activation of exact config rows; no migrations/seed/activation happen from this branch alone.
2. Confirm acceptance of the source-derived Pass namespace string `2026-11-30` and the policy for any unrecorded historical static-code redemptions.
3. Review test results/runtime before any Pages publication. A merge/publish to `main` is still awaiting specific approval.
