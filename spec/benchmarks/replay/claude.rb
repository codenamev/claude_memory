# frozen_string_literal: true

require "json"
require "open3"
require "timeout"

module Replay
  # Runs one headless Claude call and returns its parsed result.
  module Claude
    READ_ONLY_TOOLS = "Read,Grep,Glob"
    TIMEOUT_SECONDS = 240
    MAX_BUDGET_USD = "1.00"

    Reply = Data.define(:text, :structured, :cost, :tokens, :turns, :error, :tools) do
      def initialize(tools: [], **rest) = super
    end

    module_function

    # @param prompt [String]
    # @param args [Array<String>] extra CLI flags
    # @return [Reply] with :error set when the call failed
    def ask(prompt, model:, dir:, args: [])
      command = ["claude", "-p", "--model", model, "--output-format", "json", "--no-session-persistence",
        "--strict-mcp-config", "--max-budget-usd", MAX_BUDGET_USD, *args]
      command.concat(["--verbose"]) if args.include?("stream-json")
      out, err, status = Timeout.timeout(TIMEOUT_SECONDS) do
        Open3.capture3(*command, stdin_data: prompt, chdir: dir)
      end
      parse(out, err, status)
    rescue Timeout::Error
      failure("timed out after #{TIMEOUT_SECONDS}s")
    end

    def parse(out, err, status)
      events = out.start_with?("{\"type\"") ? out.each_line.filter_map { |line| parse_line(line) } : [JSON.parse(out)]
      json = events.reverse.find { |event| event.key?("result") || event["type"] == "result" || event["is_error"] } || events.last
      failed = json["is_error"] || !status.success?
      Reply.new(
        text: json["result"].to_s,
        structured: json["structured_output"],
        cost: json["total_cost_usd"].to_f,
        tokens: json.fetch("usage", {}).sum { |key, value| (key.end_with?("input_tokens") && value.is_a?(Integer)) ? value : 0 },
        turns: json["num_turns"].to_i,
        tools: tool_calls(events),
        error: failed ? (json["subtype"] || json["result"] || err).to_s : nil
      )
    rescue JSON::ParserError
      failure((err.empty? ? out : err)[0, 300])
    end

    def parse_line(line)
      JSON.parse(line)
    rescue JSON::ParserError
      nil
    end

    # @return [Array<String>] "Name {input}" for each call
    def tool_calls(events)
      events.select { |event| event["type"] == "assistant" }
        .flat_map { |event| Array(event.dig("message", "content")) }
        .select { |block| block["type"] == "tool_use" }
        .map { |block| "#{block["name"]} #{JSON.generate(block["input"])}" }
    end

    def failure(message)
      Reply.new(text: "", structured: nil, cost: 0.0, tokens: 0, turns: 0, error: message)
    end
  end
end
