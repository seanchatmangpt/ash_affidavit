# BLOCKED: ERRC Row E27 — Ontology-Projection Drift (`ash_affidavit`)

- **Status**: `BLOCKED(UPSTREAM_PACK_TEMPLATES)` (`broken_term: R_missing_replay` / `mu_unlawful`)
- **Subject**: `/Users/sac/ash_affidavit` at HEAD `affe916a65d67d68c5bc20acb8785d7a1a12de80`
- **Originating commit**: `857eff256069d126e397d642486472074be3d539`
- **Gate command**: `cd /Users/sac/ash_affidavit && bash scripts/render_extension.sh --check`
- **Gate exit code**: `68` (`REFUSED:DRIFT lib/ash_affidavit/resource.ex differs from the projection`)
- **Pinned pack**: `ash-extension-pack` `0.3.0`, `ext_pack_base_commit = 80d429f13cc887f66855ba4029f6d83aa3a8098f`, `ext_pack_content_digest = 978decb1f420589b5c0d1f714d54a5949b5f23c15feb27d88e414cb0e992635e` (in `consumer-pack.pin`)
- **Upstream marketplace HEAD inspected**: `/Users/sac/ggen-marketplace` at `7175649beeb7ba4ab550f2e09419a6397957aecc`

## Root Cause Classification

**`UPSTREAM_PACK_TEMPLATES`** — the drift cannot be resolved by editing `ontology/affidavit-extension.ttl` and re-running `scripts/render_extension.sh` alone.

Commit `857eff256069d126e397d642486472074be3d539` hand-edited two generated files (`lib/ash_affidavit/resource.ex` and `lib/ash_affidavit/verify.ex`) to satisfy compile-time schema and verifier-path assertions added in `test/l16_dsl_errors_test.exs`, without updating `~/ggen-marketplace/packs/ash-extension-pack`, `ontology/affidavit-extension.ttl`, or `consumer-pack.pin`.

Comparing a clean projection from `scripts/render_extension.sh --out <tmp>` against the repository at `affe916a65d67d68c5bc20acb8785d7a1a12de80` shows:

- **Byte-identical (4 of 6 projected files)**:
  - `lib/ash_affidavit/persist.ex`
  - `lib/ash_affidavit/info.ex`
  - `lib/mix/tasks/ash_affidavit.install.ex`
  - `test/ash_affidavit_composition_test.exs`
- **Drifted (2 of 6 projected files)**:
  1. `lib/ash_affidavit/resource.ex`
  2. `lib/ash_affidavit/verify.ex`

## Exact Drift vs. Upstream Pack Capability Gaps

| File / Symbol | Hand-Edited Tree (`857eff25`) | Current Projection (`aex:`) | Upstream Gap in `~/ggen-marketplace/packs/ash-extension-pack` (both pinned `80d429f1` and HEAD `7175649b`) |
|---|---|---|---|
| `resource.ex` (`runtime.timeout_ms`) | `type: :pos_integer` | `type: :integer` (`aex:fieldType "integer"`) | `gates/020_schema_field_contract.rq:50-55` restricts `aex:fieldType` to `atom \| string \| boolean \| integer \| module \| list_atom \| list_string \| or_string_list_string \| one_of \| any`; `"pos_integer"` is not an admitted `aex:fieldType`. Required by `test/l16_dsl_errors_test.exs:71`. |
| `resource.ex` (`runtime.trusted_keys` + `hex_key/1`) | `type: {:list, {:custom, AshAffidavit.Resource, :hex_key, []}}` + `@doc false def hex_key(key)` | `type: {:list, :string}` (`aex:fieldType "list_string"`) | `ontology.ttl` and `templates/extension.ex.tmpl:185,210` have no `custom` / `list_custom` field type and no template mechanism to emit custom validator functions on `{{ module_name }}`. Required by `test/l16_dsl_errors_test.exs:72`. |
| `resource.ex` (`operation.ceiling`) | `type: {:in, [:observe, :select, :construct]}` | `type: :atom` (`aex:fieldType "atom"`) | `extension.ex.tmpl` renders `:in` nowhere; it supports `{:one_of, [...]}` via `aex:fieldType "one_of"` + `aex:FieldOneOfValue` (which would satisfy `test/l16_dsl_errors_test.exs:70`, though `resource.ex` would change from `:in` to `:one_of` and still remain blocked on the other 3 items). |
| `verify.ex` (`Verify.verify/1`, `to_error/3`) | Extracts `module = Spark.Dsl.Verifier.get_persisted(dsl_state, :module)`, takes `[first \| rest] = refusals`, and sets `module: module, path: path` on `Spark.Error.DslError` (appending `"; also: ..."` for `rest`) | `templates/verify.ex.tmpl:63-69` hardcodes `Spark.Error.DslError.exception(message: Enum.map_join(refusals, "; ", &"#{&1.code}: #{&1.detail}"), path: [])` (no `module:`, empty `path: []`) | `templates/verify.ex.tmpl` (unchanged in the `validate_delegate_module` branch at HEAD `7175649b`) discards per-refusal `path` and `:module`. Required by `test/l16_dsl_errors_test.exs:88-97`. |

## Unblocking Path (Upstream + Consumer Pin Bump)

1. In `~/ggen-marketplace/packs/ash-extension-pack`:
   - Add `pos_integer` to the closed `aex:fieldType` set in `ontology.ttl` and `gates/020_schema_field_contract.rq` (already passes through `:{{ f.field_type }}` in `templates/extension.ex.tmpl`).
   - Add first-class custom validator / `list_custom` (or `Spark.Options` custom type MFA / regex predicate) support to `ontology.ttl`, `gates/020_schema_field_contract.rq`, and `templates/extension.ex.tmpl` (or move `hex_key/1` into a hand-written type module if `templates/extension.ex.tmpl` emits `{:list, {:custom, Mod, :fun, []}}` / `{:custom, ...}` from an admitted RDF property).
   - Update `templates/verify.ex.tmpl` in the `validate_delegate_module` branch to forward `module: Spark.Dsl.Verifier.get_persisted(dsl_state, :module)` and `first.path` (with multi-refusal summary) to `Spark.Error.DslError.exception/1`.
2. In `/Users/sac/ash_affidavit`:
   - Update `ontology/affidavit-extension.ttl` (`timeout_ms` -> `pos_integer`, `trusted_keys` -> admitted custom list type, `ceiling` -> `one_of` with `observe`/`select`/`construct` `FieldOneOfValue` rows).
   - Bump `ext_pack_base_commit` and `ext_pack_content_digest` (and `ext_pack_version` if bumped) in `consumer-pack.pin`.
   - Re-run `bash scripts/render_extension.sh`, verify `bash scripts/render_extension.sh --check` exits `0`, and run `mix test test/l16_dsl_errors_test.exs`.
