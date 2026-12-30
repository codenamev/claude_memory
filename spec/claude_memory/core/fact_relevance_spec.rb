# frozen_string_literal: true

require "spec_helper"

RSpec.describe ClaudeMemory::Core::FactRelevance do
  def fact(id, object) = {id: id, subject_name: "repo", predicate: "decision", object_literal: object}

  def ids(by_source, query) = described_class.rank(by_source, query).map { |f, _score| f[:id] }

  it "puts the matching fact first within a source that holds many" do
    batch = (1..25).map { |i| fact(i, "Unrelated choice number #{i}") } << fact(99, "Sign in uses a client secret")
    expect(ids([batch], "why did we launch sign in with a client secret?").first).to eq(99)
  end

  it "keeps the source order when each source holds one fact" do
    sources = [[fact(1, "short")], [fact(2, "deploys happen on tuesday")], [fact(3, "deploys")]]
    expect(ids(sources, "deploys tuesday")).to eq([1, 2, 3])
  end

  it "ranks a match in a shared source above unrelated facts in a better one" do
    better = (1..5).map { |i| fact(i, "noise #{i}") }
    expect(ids([better, [fact(8, "noise"), fact(9, "retry limit is three")]], "retry limit").first).to eq(9)
  end

  it "returns a fact cited by two sources once" do
    shared = fact(1, "one")
    expect(ids([[shared, fact(2, "two")], [shared]], "one")).to contain_exactly(1, 2)
  end

  it "keeps facts whose own text does not match, as weak results" do
    expect(described_class.rank([[fact(1, "a b"), fact(2, "c d")]], "zebra").map(&:last)).to all(be > 0)
  end

  it "handles no facts" do
    expect(described_class.rank([], "anything")).to eq([])
  end
end
