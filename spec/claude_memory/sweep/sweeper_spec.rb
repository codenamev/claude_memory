# frozen_string_literal: true

require "tmpdir"
require "fileutils"
require "securerandom"

RSpec.describe ClaudeMemory::Sweep::Sweeper do
  let(:db_path) { File.join(Dir.tmpdir, "sweeper_test_#{Process.pid}.sqlite3") }
  let(:store) { ClaudeMemory::Store::SQLiteStore.new(db_path) }
  let(:sweeper) { described_class.new(store) }

  after do
    store.close
    FileUtils.rm_f(db_path)
  end

  def create_fact(status:, days_ago:)
    entity_id = store.find_or_create_entity(type: "repo", name: "test")
    created_at = (Time.now - days_ago * 86400).utc.iso8601
    store.facts.insert(
      subject_entity_id: entity_id,
      predicate: "test_pred",
      object_literal: "test_obj",
      status: status,
      created_at: created_at
    )
  end

  def create_content(days_ago:)
    ingested_at = (Time.now - days_ago * 86400).utc.iso8601
    store.content_items.insert(
      source: "test",
      ingested_at: ingested_at,
      text_hash: SecureRandom.hex(16),
      byte_len: 100,
      raw_text: "test content"
    )
  end

  describe "#run!" do
    it "returns stats" do
      stats = sweeper.run!
      expect(stats).to include(:proposed_facts_expired, :disputed_facts_expired, :elapsed_seconds)
    end

    it "runs the FTS rank self-heal step (#69) and reports it in stats" do
      stats = sweeper.run!
      expect(stats).to have_key(:fts_rank_repaired)
      expect(stats[:fts_rank_repaired]).to be false # healthy DB needs no rebuild
    end

    it "honors budget" do
      stats = sweeper.run!(budget_seconds: 10)
      expect(stats[:budget_honored]).to be true
    end

    context "proposed facts expiration" do
      it "expires old proposed facts" do
        create_fact(status: "proposed", days_ago: 20)
        stats = sweeper.run!
        expect(stats[:proposed_facts_expired]).to eq(1)
      end

      it "does not expire recent proposed facts" do
        create_fact(status: "proposed", days_ago: 5)
        stats = sweeper.run!
        expect(stats[:proposed_facts_expired]).to eq(0)
      end

      it "does not expire active facts" do
        create_fact(status: "active", days_ago: 20)
        stats = sweeper.run!
        expect(stats[:proposed_facts_expired]).to eq(0)
      end
    end

    context "disputed facts expiration" do
      it "expires old disputed facts" do
        create_fact(status: "disputed", days_ago: 35)
        stats = sweeper.run!
        expect(stats[:disputed_facts_expired]).to eq(1)
      end

      it "does not expire recent disputed facts" do
        create_fact(status: "disputed", days_ago: 20)
        stats = sweeper.run!
        expect(stats[:disputed_facts_expired]).to eq(0)
      end
    end

    context "orphaned provenance" do
      it "deletes provenance for deleted facts" do
        store.db.run("PRAGMA foreign_keys = OFF")
        store.provenance.insert(fact_id: 99999, quote: "orphaned", strength: "stated")
        store.db.run("PRAGMA foreign_keys = ON")

        stats = sweeper.run!
        expect(stats[:orphaned_provenance_deleted]).to eq(1)
      end
    end

    context "old content pruning" do
      it "prunes unreferenced old content" do
        create_content(days_ago: 35)
        stats = sweeper.run!
        expect(stats[:old_content_pruned]).to eq(1)
      end

      it "does not prune content with provenance" do
        content_id = create_content(days_ago: 35)
        fact_id = create_fact(status: "active", days_ago: 1)
        store.insert_provenance(fact_id: fact_id, content_item_id: content_id, quote: "test")

        stats = sweeper.run!
        expect(stats[:old_content_pruned]).to eq(0)
      end

      it "does not prune recent content" do
        create_content(days_ago: 10)
        stats = sweeper.run!
        expect(stats[:old_content_pruned]).to eq(0)
      end
    end

    context "custom config" do
      it "respects custom TTLs" do
        custom_sweeper = described_class.new(store, config: {proposed_fact_ttl_days: 5})
        create_fact(status: "proposed", days_ago: 10)
        stats = custom_sweeper.run!
        expect(stats[:proposed_facts_expired]).to eq(1)
      end
    end

    it "includes escalation_level in stats" do
      stats = sweeper.run!
      expect(stats[:escalation_level]).to eq(:normal)
    end
  end

  describe "#run_with_escalation!" do
    it "stays at normal level when normal sweep makes progress" do
      create_fact(status: "proposed", days_ago: 20)
      stats = sweeper.run_with_escalation!
      expect(stats[:escalation_level]).to eq(:normal)
      expect(stats[:proposed_facts_expired]).to eq(1)
    end

    it "escalates to aggressive when normal finds nothing" do
      # Fact at 10 days — too recent for normal (14-day TTL)
      # but old enough for aggressive (7-day TTL = 14/2)
      create_fact(status: "proposed", days_ago: 10)
      stats = sweeper.run_with_escalation!
      expect(stats[:escalation_level]).to eq(:aggressive)
      expect(stats[:proposed_facts_expired]).to be >= 1
    end

    it "escalates to fallback when aggressive finds nothing" do
      # Fact at 3 days — too recent for even aggressive TTL (7 days)
      create_fact(status: "proposed", days_ago: 3)
      stats = sweeper.run_with_escalation!
      expect(stats[:escalation_level]).to eq(:fallback)
      expect(stats[:proposed_facts_expired]).to eq(1)
    end

    it "stays at normal when nothing to sweep at all" do
      # Only active facts — no proposed/disputed to expire
      create_fact(status: "active", days_ago: 100)
      stats = sweeper.run_with_escalation!
      # No progress at any level, but no proposed/disputed facts exist
      expect(stats[:escalation_level]).to eq(:normal)
    end
  end

  describe "fact aging" do
    def insert_old_fact(predicate, status: "active", **attrs)
      entity_id = store.find_or_create_entity(type: "repo", name: "repo")
      id = store.insert_fact(subject_entity_id: entity_id, predicate: predicate, object_literal: "x", status: status)
      store.facts.where(id: id).update(created_at: "2020-01-01T00:00:00Z", **attrs)
      id
    end

    it "does NOT expire a fact however long it goes unratified" do
      id = insert_old_fact("convention", status: "expiring", expiring_since: "2020-07-01T00:00:00Z")
      3.times { described_class.new(store).run! }
      expect(store.facts.where(id: id).get(:status)).to eq("expiring")
    end

    it "retires a regex guess for good, even one that 0.14.0 expired by age" do
      id = insert_old_fact("uses_framework", status: "expired", expiring_since: "2020-07-01T00:00:00Z")
      content_id = store.upsert_content_item(source: "claude_code", text_hash: "a" * 64, byte_len: 1, raw_text: "x")
      store.insert_provenance(fact_id: id, content_item_id: content_id, quote: "x", strength: "inferred")

      2.times { described_class.new(store).run! }
      expect(store.facts.where(id: id).first).to include(status: "expired", expiring_since: nil)
    end
  end
end
