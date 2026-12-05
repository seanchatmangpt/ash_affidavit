# code-alignment — ash_affidavit v26.11.17

Standing: PASS

## Identity
- Path: `/Users/sac/ash_affidavit`
- Branch at generation: main
- HEAD: 56131a7c244c6d9ad5f751327cbaacf3f3bdde4c
- Tracked files: 139
- Tracked docs markdown: 34

## Build manifests (tracked at the commit above)
- `mix.exs`
- `ggen.toml`
- `.tool-versions`
- `AGENTS.md`
- `README.md`

## Top-level layout (tracked file counts)
- `.`: 19
- `.github`: 3
- `LICENSES`: 1
- `config`: 1
- `contracts`: 1
- `docs`: 39
- `documentation`: 4
- `examples`: 1
- `lib`: 31
- `ontology`: 4
- `priv`: 5
- `scripts`: 3
- `test`: 24
- `usage-rules`: 3

## Prior doc waves
- `docs/jira/v26.11.10`
- `docs/jira/v26.11.12`
- `docs/jira/v26.11.16`

## Falsifiers
- Any tracked path above absent at HEAD, or a count differing from `git ls-files`.
- HEAD sha not equal to or an ancestor of the live HEAD.

## Acceptance
```bash
python3 ~/zcode-cli/scripts/docs_v261117.py validate /Users/sac/ash_affidavit
```
Expected: exit 0 and `PASS`.

## See Also
- `~/zcode-cli/scripts/docs_v261117.py`
