# SPDX-FileCopyrightText: 2026 ash_affidavit contributors
#
# SPDX-License-Identifier: MIT

defmodule AshAffidavit.DossierTest do
  use ExUnit.Case, async: false

  alias AshAffidavit.Dossier.{CycloneDx, Fria, Oscal, Seal, Vex}

  doctest AshAffidavit.Dossier.Common
  doctest AshAffidavit.Dossier.CycloneDx
  doctest AshAffidavit.Dossier.Vex
  doctest AshAffidavit.Dossier.Oscal
  doctest AshAffidavit.Dossier.Fria

  @bom %{
    "serial_number" => "urn:uuid:22222222-2222-2222-2222-222222222222",
    "timestamp" => "2026-12-03T00:00:00Z",
    "components" => [
      %{"bom_ref" => "z", "name" => "z", "version" => "2", "purl" => "pkg:hex/z@2"},
      %{"bom_ref" => "a", "name" => "a", "version" => "1"}
    ],
    "dependencies" => [%{"dependent" => "a", "depends_on" => ["z"]}]
  }

  test "cyclonedx sorts components and carries dependencies" do
    assert {:ok, bom} = CycloneDx.build(@bom)
    assert Enum.map(bom["components"], & &1["bom-ref"]) == ["a", "z"]
    assert [%{"ref" => "a", "dependsOn" => ["z"]}] = bom["dependencies"]
  end

  test "cyclonedx refuses missing component version and bad serial" do
    bad = put_in(@bom, ["components"], [%{"bom_ref" => "a", "name" => "a"}])
    assert {:refused, %{code: :missing_field, details: %{field: "version"}}} = CycloneDx.build(bad)
    assert {:refused, %{code: :bad_field}} = CycloneDx.build(%{@bom | "serial_number" => "nope"})
  end

  test "vex enforces OpenVEX status requirements" do
    base = %{"id" => "i", "author" => "a", "timestamp" => "t"}
    ok = %{"vulnerability" => "CVE-1", "products" => ["p"], "status" => "fixed"}
    assert {:ok, %{"statements" => [%{"products" => [%{"@id" => "p"}]}]}} = Vex.build(Map.put(base, "statements", [ok]))

    assert {:refused, %{details: %{field: "action_statement"}}} =
             Vex.build(Map.put(base, "statements", [%{ok | "status" => "affected"}]))

    assert {:refused, %{code: :bad_field}} = Vex.build(Map.put(base, "statements", [%{ok | "status" => "maybe"}]))
  end

  test "oscal builds results and refuses bad status" do
    f = %{"uuid" => "f1", "control_id" => "ac-2", "status" => "not-satisfied", "description" => "d"}
    input = %{"uuid" => "u", "title" => "t", "timestamp" => "2026-12-03T00:00:00Z", "findings" => [f]}
    assert {:ok, d} = Oscal.build(input)

    assert [%{"findings" => [%{"target" => %{"status" => %{"state" => "not-satisfied"}}}]}] =
             d["assessment-results"]["results"]

    assert {:refused, %{code: :bad_field}} = Oscal.build(%{input | "findings" => [%{f | "status" => "x"}]})
  end

  @fria %{
    "deployer" => "Acme",
    "process_description" => "p",
    "period" => "2026",
    "affected_categories" => ["applicants"],
    "risks" => ["bias"],
    "human_oversight" => "reviewer",
    "governance_measures" => ["audit"],
    "deviation" => %{"occurred" => false}
  }

  test "fria section 5.1 deviation requires compensating controls" do
    assert {:ok, %{"sections" => %{"5_1_deviation" => %{"occurred" => false}}}} = Fria.build(@fria)

    dev = %{"occurred" => true, "description" => "late review"}
    assert {:refused, %{details: %{field: "compensating_controls"}}} = Fria.build(%{@fria | "deviation" => dev})

    dev = Map.put(dev, "compensating_controls", ["double review"])

    assert {:ok, %{"sections" => %{"5_1_deviation" => %{"compensating_controls" => ["double review"]}}}} =
             Fria.build(%{@fria | "deviation" => dev})
  end

  test "canonical_json is key-order independent" do
    assert Seal.canonical_json(%{"b" => 1, "a" => [%{"d" => 1, "c" => 2}]}) ==
             Seal.canonical_json(%{"a" => [%{"c" => 2, "d" => 1}], "b" => 1})

    assert Seal.canonical_json(%{"b" => 1, "a" => 2}) == ~s({"a":2,"b":1})
  end

  test "seal refuses empty dossier and unknown opcode without touching the engine" do
    assert {:refused, %{code: :missing_field}} = Seal.seal(%{})
    assert {:refused, %{code: :bad_field}} = Seal.seal(%{"x" => %{}}, opcode: 0x0001)
  end

  test "seal against an unregistered host returns a typed refusal struct, no engine needed" do
    {:ok, bom} = CycloneDx.build(@bom)

    assert {:refused, %AshAffidavit.Refusal{code: :host_not_started, message: msg}} =
             Seal.seal(%{"cyclonedx" => bom}, server: :ash_affidavit_no_such_host)

    assert is_binary(msg)
  end

  @tag :engine
  test "seal yields a 64-hex BLAKE3 digest through the real engine" do
    if Process.whereis(AshAffidavit.Pool) == nil do
      start_supervised!({AshAffidavit.Pool, size: 1})
    end

    {:ok, bom} = CycloneDx.build(@bom)

    assert {:ok, %{digest_hex: hex, opcode: 0x0505, canonical_bytes: bytes}} =
             Seal.seal(%{"cyclonedx" => bom})

    assert hex =~ ~r/^[0-9a-f]{64}$/
    assert bytes == Seal.canonical_json(%{"cyclonedx" => bom})
    assert {:ok, %{digest_hex: ^hex}} = Seal.seal(%{"cyclonedx" => bom})
  end
end
