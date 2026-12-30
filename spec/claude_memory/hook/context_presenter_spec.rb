# frozen_string_literal: true

require "spec_helper"

# Pure presentation — no store, no manager, no DB.
RSpec.describe ClaudeMemory::Hook::ContextPresenter do
  describe ".section" do
    it "renders a titled bullet list" do
      out = described_class.section("Decisions", ["use SQLite", "prefer do...end"])
      expect(out).to eq("## Decisions\n- use SQLite\n- prefer do...end")
    end

    it "compacts and de-dupes, returning nil when empty" do
      expect(described_class.section("X", [nil, nil])).to be_nil
      expect(described_class.section("X", ["a", "a", nil])).to eq("## X\n- a")
    end
  end

  describe ".fact_line" do
    it "formats subject.predicate = object" do
      fact = {subject_name: "repo", predicate: "uses_database", object_literal: "sqlite"}
      expect(described_class.fact_line(fact, stale_threshold_days: 14)).to eq("repo.uses_database = sqlite")
    end

    it "falls back to the bare object when subject/predicate are missing" do
      expect(described_class.fact_line({object_literal: "just a note"}, stale_threshold_days: 14))
        .to eq("just a note")
    end

    it "returns nil when there is nothing to render" do
      expect(described_class.fact_line({}, stale_threshold_days: 14)).to be_nil
      expect(described_class.fact_line(nil, stale_threshold_days: 14)).to be_nil
    end
  end

  describe ".observation_reflection" do
    it "lists candidates with promote/consolidate instructions" do
      out = described_class.observation_reflection([{id: 7, corroboration_count: 3, body: "use SQLite"}])
      expect(out).to include("## Observation Reflection")
      expect(out).to include("memory.promote_observation")
      expect(out).to include("[obs #7 ×3] use SQLite")
    end
  end
end
