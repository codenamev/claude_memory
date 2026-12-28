# frozen_string_literal: true

require "spec_helper"
require "json"

RSpec.describe ClaudeMemory::Ingest::ConversationText do
  def lines(*records) = records.map { |r| r.is_a?(String) ? r : JSON.generate(r) }.join("\n")

  def message(type, content, **extra) = {type: type, message: {role: type, content: content}, **extra}

  it "keeps what the user and Claude said, in order" do
    raw = lines(message("user", "Use SQLite"), message("assistant", [{type: "text", text: "Done."}]))
    expect(described_class.extract(raw)).to eq("User: Use SQLite\n\nClaude: Done.")
  end

  it "drops tool calls, tool output, thinking, and harness records" do
    raw = lines(
      message("assistant", [{type: "thinking", thinking: "hmm"}, {type: "tool_use", name: "Bash", input: {command: "ls"}}]),
      message("user", [{type: "tool_result", content: "redis mysql heroku"}]),
      {type: "system", content: "docker"},
      {type: "attachment", attachment: {type: "hook_success", stdout: "kubernetes"}}
    )
    expect(described_class.extract(raw)).to eq("")
  end

  it "drops meta and subagent messages" do
    raw = lines(message("user", "injected", isMeta: true), message("assistant", "subagent", isSidechain: true))
    expect(described_class.extract(raw)).to eq("")
  end

  it "keeps prompts typed while Claude was working" do
    raw = lines({type: "attachment", attachment: {type: "queued_command", prompt: "also fix the docs"}})
    expect(described_class.extract(raw)).to eq("User: also fix the docs")
  end

  it "does NOT discard lines it cannot parse" do
    raw = lines('{"type":"user","message":{"content":"cut o', message("user", "hello"))
    expect(described_class.extract(raw)).to eq("{\"type\":\"user\",\"message\":{\"content\":\"cut o\n\nUser: hello")
  end

  it "tolerates invalid UTF-8 and nil" do
    expect(described_class.extract("plain \xFF text")).to include("plain")
    expect(described_class.extract(nil)).to eq("")
  end
end
