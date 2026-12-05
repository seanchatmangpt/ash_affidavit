# BLOCKED: ERRC Row E27 — Ontology-Projection Verification Status (`ash_affidavit`)

- **Status**: `PARTIAL_ALIVE` (upstream template gaps resolved at `ggen-marketplace @ 3cb628104f8217f002e258fcd3f18ccc3f3f929b`; full `render_extension.sh --check` / `mix test` awaiting cold Mix dep compilation after `oclnr` cleared `deps/`)
- **Pinned pack**: `ash-extension-pack` `0.5.0`, `ext_pack_base_commit = "3cb628104f8217f002e258fcd3f18ccc3f3f929b"`, `ext_pack_content_digest = "cc57038fffd3111b2fd5cd0d0943eca990d5e55b442ea9539ae6ba0d526c0643"` (in `consumer-pack.pin`)
- **Verified offline (`exit 0`)**:
  - `ggen sync run --skip-ea-admission` against `git archive 3cb628104 packs/ash-extension-pack`
  - Standalone `Code.format_string!(..., line_length: 120)` + `cmp -s` byte parity on `persist.ex`, `verify.ex`, `info.ex`, `ash_affidavit.install.ex`, `ash_affidavit_composition_test.exs`, and re-projected `lib/ash_affidavit/resource.ex`
  - `Code.string_to_quoted!` across all 6 projected files + `lib/ash_affidavit/resource/validate.ex`
- **Remaining verification command**:
  - `cd /Users/sac/ash_affidavit && bash scripts/render_extension.sh --check && ALLOW_SKIP_PACK_ROOT=1 mix test test/l16_dsl_errors_test.exs test/ash_affidavit_dsl_test.exs test/ash_affidavit_extension_render_test.exs test/ash_affidavit_install_test.exs test/ash_affidavit_consumer_parity_test.exs`
