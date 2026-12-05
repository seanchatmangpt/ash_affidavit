# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT

# Live courts need an external pack export; each is excluded with a stderr reason when its variable is unset.
# Each variable names the marketplace EXPORT ROOT (the directory that contains packs/), not a pack directory.
courts = [
  {:pack_root, "ASH_AFFIDAVIT_PACK_ROOT", "live consume.sh regeneration and the pack fingerprint court"},
  {:ext_pack, "ASH_AFFIDAVIT_EXT_PACK_ROOT", "live render_extension.sh regeneration"}
]

exclude =
  for {tag, var, what} <- courts, System.get_env(var) in [nil, ""] do
    IO.puts(:stderr, "[SKIP] ash_affidavit tests: :#{tag} excluded (#{what}); #{var} is unset")
    tag
  end

if :pack_root in exclude and System.get_env("ALLOW_SKIP_PACK_ROOT") != "1" do
  IO.puts(
    :stderr,
    "REFUSED: ASH_AFFIDAVIT_PACK_ROOT is unset; set it, or ALLOW_SKIP_PACK_ROOT=1 to skip the :pack_root courts loudly"
  )

  System.halt(1)
end

if exclude != [] and System.get_env("CI") == "1" do
  IO.puts(:stderr, "REFUSED: CI=1 forbids excluded live courts: #{inspect(exclude)}")
  System.halt(1)
end

exclude =
  if System.get_env("AFFIDAVIT_ENGINE") == "1" do
    exclude
  else
    IO.puts(:stderr, "[SKIP] :engine tests excluded (no host); set AFFIDAVIT_ENGINE=1 with a started AshAffidavit.Host")
    [:engine | exclude]
  end

ExUnit.start(exclude: exclude)
