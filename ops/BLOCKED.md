# BLOCKED: ERRC Row E27 — Ontology-Projection Verification Status (`ash_affidavit`)

- **HEAD SHA**: `dd20647b57060b1ace6b372a709b571ba4d6715f`
- **Status**: `PARTIAL_ALIVE` (upstream template gaps resolved at `ggen-marketplace @ 3cb628104f8217f002e258fcd3f18ccc3f3f929b`; at `ash_affidavit @ dd20647b57060b1ace6b372a709b571ba4d6715f`, `render_extension.sh --check`, scoped E27 `mix test` [`22 passed, 9 excluded`], and full `mix test` [`239 passed (18 doctests, 221 tests), 11 excluded`] verified `exit 0`, with exclusions under `[:engine, :pack_root, :ext_pack]`)
- **Pinned pack**: `ash-extension-pack` `0.5.0`, `ext_pack_base_commit = "3cb628104f8217f002e258fcd3f18ccc3f3f929b"`, `ext_pack_content_digest = "cc57038fffd3111b2fd5cd0d0943eca990d5e55b442ea9539ae6ba0d526c0643"` (in `consumer-pack.pin`)
- **Verified offline (`exit 0`)**:
  - `ggen sync run --skip-ea-admission` against `git archive 3cb628104 packs/ash-extension-pack`
  - Standalone `Code.format_string!(..., line_length: 120)` + `cmp -s` byte parity on `persist.ex`, `verify.ex`, `info.ex`, `ash_affidavit.install.ex`, `ash_affidavit_composition_test.exs`, and re-projected `lib/ash_affidavit/resource.ex`
  - `Code.string_to_quoted!` across all 6 projected files + `lib/ash_affidavit/resource/validate.ex`
- **Verified (`W05-L16` at `dd20647b57060b1ace6b372a709b571ba4d6715f`, `exit 0`)**:
  - `HEX_OFFLINE=1 MIX_BUILD_ROOT=_build-lane-w05-l16 MIX_DEPS_PATH=_build-lane-w05-l16/deps mix deps.get` (`exit 0`)
  - `bash scripts/render_extension.sh --check` (`exit 0`): `render_extension: 2 renders byte-identical, 6 files equal the tree (pack cc57038fffd3111b2fd5cd0d0943eca990d5e55b442ea9539ae6ba0d526c0643)`
  - Scoped `mix test`: `ALLOW_SKIP_PACK_ROOT=1 HEX_OFFLINE=1 MIX_BUILD_ROOT=_build-lane-w05-l16 MIX_DEPS_PATH=_build-lane-w05-l16/deps MIX_ENV=test mix test test/l16_dsl_errors_test.exs test/ash_affidavit_dsl_test.exs test/ash_affidavit_extension_render_test.exs test/ash_affidavit_install_test.exs test/ash_affidavit_consumer_parity_test.exs` (`exit 0`, `Result: 22 passed, 9 excluded` under `[:engine, :pack_root, :ext_pack]`)
  - Full `mix test`: `ALLOW_SKIP_PACK_ROOT=1 HEX_OFFLINE=1 MIX_BUILD_ROOT=_build-lane-w05-l16 MIX_DEPS_PATH=_build-lane-w05-l16/deps MIX_ENV=test mix test` (`exit 0`, `Result: 239 passed (18 doctests, 221 tests), 11 excluded` under `[:engine, :pack_root, :ext_pack]`)
- **Remaining excluded tags (`test/test_helper.exs`)**:
  - `:engine` (requires `AFFIDAVIT_ENGINE=1` with a started `AshAffidavit.Host`)
  - `:pack_root` (requires `ASH_AFFIDAVIT_PACK_ROOT`; skipped via `ALLOW_SKIP_PACK_ROOT=1`)
  - `:ext_pack` (requires `ASH_AFFIDAVIT_EXT_PACK_ROOT`)
