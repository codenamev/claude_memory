# frozen_string_literal: true

require "spec_helper"
require "json"
require "tmpdir"
%w[claude sessions questions backfill arms grader history_server].each { |f| require_relative "../../benchmarks/replay/#{f}" }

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

    it "reads the answer and tool calls from a stream" do
      out = [{type: "system"}, {type: "assistant", message: {content: [{type: "tool_use", name: "Grep", input: {path: "x"}}]}},
        {type: "result", result: "yes", total_cost_usd: 0.1, num_turns: 1, is_error: false}].map { |e| JSON.generate(e) }.join("\n")
      expect(described_class.parse(out, "", ok)).to have_attributes(text: "yes", tools: ['Grep {"path":"x"}'], error: nil)
    end

    it "reports failures instead of treating them as answers" do
      expect(described_class.parse(JSON.generate(is_error: true, subtype: "error_max_budget"), "", ok).error).to eq("error_max_budget")
      expect(described_class.parse("not json", "boom", ok).error).to eq("boom")
    end
  end

  describe Replay::Sessions do
    it "ignores everything recorded after the cutoff" do
      project = File.join(dir, "repo").tap { |d| FileUtils.mkdir_p(File.join(d, ".git")) }
      records = (1..7).map do |day|
        JSON.generate(type: "user", cwd: project, timestamp: "2026-01-0#{day}T00:00:00Z", message: {content: "day #{day}"})
      end
      FileUtils.mkdir_p(File.join(dir, "logs", "p"))
      File.write(File.join(dir, "logs", "p", "s.jsonl"), records.join("\n"))

      session = described_class.new(root: File.join(dir, "logs"), cutoff: "2026-01-05T12:00:00Z").all.first
      expect(session.conversation).to include("day 5")
      expect(session.conversation + session.raw).not_to include("day 6")
      expect(session.date).to eq("2026-01-05T00:00:00Z")
      expect(described_class.new(root: File.join(dir, "logs"), cutoff: "2026-01-05T00:30:00Z").all).to be_empty
    end
  end

  describe Replay::Questions do
    it "keeps only questions whose evidence is really in the conversation" do
      session = Replay::Sessions::Session.new(id: "s", raw: "", project_path: "/p", date: "2026-01-01",
        conversation: "User: Ship on Tuesday, because support is staffed.")
      questions = [{"question" => "a", "evidence" => "ship on tuesday"}, {"question" => "b", "evidence" => "ship on Friday"}]
      allow(Replay::Claude).to receive(:ask)
        .and_return(Replay::Claude::Reply.new(text: "", structured: {"questions" => questions}, cost: 0.1, tokens: 0, turns: 1, error: nil))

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

    it "adds only its own material to each later condition" do
      arms.instance_variable_set(:@injected, "facts")
      native = arms.args("native")
      question = {"session" => "abc"}
      others = %w[memory history facts raw tool scale holdout].to_h { |arm| [arm, arms.args(arm, question)] }

      expect(others.values.map { |args| args.first(native.size) }).to all(eq(native))
      expect(others.values_at("history", "raw", "scale", "holdout").join).not_to include("mcpServers")
      expect(others["facts"].join).not_to include(File.join(dir, "history"))
    end

    it "does not mention memory to the product condition, and gives it its own hook" do
      args = arms.args("product").join(" ")
      expect(args).to include("hook context")
      expect(args).not_to include("append-system-prompt")
      expect(arms.dir("product")).to end_with("/installed")
    end

    it "hides only the question's own session in the holdout" do
      session = Replay::Sessions::Session
      pool = %w[aaaaaaaa bbbbbbbb].map { |id| session.new(id: id, raw: "", project_path: "/p", date: "2026-01-01T00", conversation: id) }
      described_class.new("/project", root: dir, sessions: [], pool: pool).hold_out("session" => "aaaaaaaa")

      expect(Dir.children(File.join(dir, "holdout-aaaaaaaa"))).to eq(["2026-01-01-bbbbbbbb.txt"])
    end
  end

  describe Replay::HistoryServer do
    it "finds passages and reads around them" do
      File.write(File.join(dir, "s1.txt"), Array.new(6) { |i| "Claude: part #{i} #{"filler " * 200}" }.join("\n\n") + "\n\nUser: ship on Tuesday")
      server = described_class.new(dir)

      expect(server.search("which day do we ship?")).to include("ship on Tuesday")
      expect(server.read("s1", 1)).to include("part 0").and include("part 3")
      expect(server.search("zebra")).to eq("No matches.")
    end
  end
end
