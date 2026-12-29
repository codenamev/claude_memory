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

    Reply = Data.define(:text, :structured, :cost, :tokens, :turns, :error)

    module_function

    # @param prompt [String]
    # @param args [Array<String>] extra CLI flags
    # @return [Reply] with :error set when the call failed
    def ask(prompt, model:, dir:, args: [])
      command = ["claude", "-p", "--model", model, "--output-format", "json", "--no-session-persistence",
        "--strict-mcp-config", "--max-budget-usd", MAX_BUDGET_USD, *args]
      out, err, status = Timeout.timeout(TIMEOUT_SECONDS) do
        Open3.capture3(*command, stdin_data: prompt, chdir: dir)
      end
      parse(out, err, status)
    rescue Timeout::Error
      failure("timed out after #{TIMEOUT_SECONDS}s")
    end

    def parse(out, err, status)
      json = JSON.parse(out)
      failed = json["is_error"] || !status.success?
      Reply.new(
        text: json["result"].to_s,
        structured: json["structured_output"],
        cost: json["total_cost_usd"].to_f,
        tokens: json.fetch("usage", {}).sum { |key, value| (key.end_with?("input_tokens") && value.is_a?(Integer)) ? value : 0 },
        turns: json["num_turns"].to_i,
        error: failed ? (json["subtype"] || json["result"] || err).to_s : nil
      )
    rescue JSON::ParserError
      failure((err.empty? ? out : err)[0, 300])
    end

    def failure(message)
      Reply.new(text: "", structured: nil, cost: 0.0, tokens: 0, turns: 0, error: message)
    end
  end
end
