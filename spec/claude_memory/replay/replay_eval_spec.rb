# frozen_string_literal: true

require "spec_helper"
require "json"
require "tmpdir"
%w[claude sessions questions arms grader].each { |f| require_relative "../../benchmarks/replay/#{f}" }

RSpec.describe "Replay evaluation" do
  let(:dir) { Dir.mktmpdir }

  after { FileUtils.remove_entry(dir) }

  describe Replay::Claude do
    let(:ok) { instance_double(Process::Status, success?: true) }

    it "reads the answer, cost, and all input tokens" do
      out = JSON.generate(result: "yes", total_cost_usd: 0.5, num_turns: 2, is_error: false,
        usage: {input_tokens: 1, cache_read_input_tokens: 10, output_tokens: 99})
      expect(described_class.parse(out, "", ok)).to have_attributes(text: "yes", cost: 0.5, tokens: 11, error: nil)
    end

    it "reports failures instead of treating them as answers" do
      expect(described_class.parse(JSON.generate(is_error: true, subtype: "error_max_budget"), "", ok).error).to eq("error_max_budget")
      expect(described_class.parse("not json", "boom", ok).error).to eq("boom")
    end
  end

  describe Replay::Questions do
    it "keeps only questions whose evidence is really in the conversation" do
      session = Replay::Sessions::Session.new(id: "s", path: "p", project_path: "/p", date: "2026-01-01",
        conversation: "User: Ship on Tuesday, because support is staffed.")
      questions = [{"question" => "a", "evidence" => "ship on tuesday"}, {"question" => "b", "evidence" => "ship on Friday"}]
      allow(Replay::Claude).to receive(:ask)
        .and_return(Replay::Claude::Reply.new("", {"questions" => questions}, 0.1, 0, 1, nil))

      kept, cost = described_class.new(model: "m", dir: dir).for(session, count: 5)
      expect(kept.map { |q| q["question"] }).to eq(["a"])
      expect(cost).to eq(0.1)
    end
  end

  describe Replay::Arms do
    let(:arms) { described_class.new("/project", root: dir, sessions: []) }

    it "gives the no-memory condition no memory, notes, tools, or project instructions" do
      expect(arms.dir("none")).to end_with("/bare")
      expect(arms.args("none")).to eq(["--tools", "Read,Grep,Glob", "--safe-mode"])
    end

    it "adds only its own feature to each later condition" do
      arms.instance_variable_set(:@injected, "facts")
      native = arms.args("native")
      expect(arms.args("memory").first(native.size)).to eq(native)
      expect(arms.args("history").first(native.size)).to eq(native)
      expect(arms.args("history").join).not_to include("mcpServers")
      expect(arms.args("memory").join).not_to include(File.join(dir, "history"))
    end
  end
end
