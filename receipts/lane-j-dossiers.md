# Lane J dossiers

Standing: UNVERIFIED

Files (lib/ash_affidavit/dossier/): common.ex, cyclone_dx.ex, vex.ex, oscal.ex, fria.ex, seal.ex.
Test: test/dossier/dossier_test.exs.

Verified by reading: Refusal codes used exist (missing_field, bad_field, malformed_response);
Seal digests via the engine's `derive_subject_digest` (BLAKE3, no host BLAKE3 dep).

UNVERIFIED: compile, tests, doctests, formatting (never run). Seal opcodes 0x0505/0x0502 are
carried as data in the result; no engine request for them is issued (no existing wrapper found).
Seal calls AshAffidavit.Engine, so it is not in the popcorn cut-list concern. Engine-dependent test
branch tolerates `:host_not_started`. The Seal moduledoc cites `verify_certified_receipt/4`
as the envelope check, but Seal compares subject_digest itself.
Not-needed: NEEDS ash.codegen: no.
