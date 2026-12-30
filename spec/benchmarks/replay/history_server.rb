# frozen_string_literal: true

# MCP server offering full-text search over a folder of conversation text.
# Usage: ruby history_server.rb DIR

require "json"
require "extralite"

module Replay
  class HistoryServer
    CHUNK_CHARS = 1_500
    MAX_RESULTS = 8

    TOOLS = [
      {name: "search_history",
       description: "Full-text search over past conversations. Returns the best matching passages with their session and position.",
       inputSchema: {type: "object", required: ["query"], properties: {query: {type: "string", description: "Keywords"}}}},
      {name: "read_history",
       description: "Read the passages around a position in one session.",
       inputSchema: {type: "object", required: %w[session position],
                     properties: {session: {type: "string"}, position: {type: "integer"}}}}
    ].freeze

    def initialize(dir)
      @db = Extralite::Database.new(":memory:")
      @db.execute("CREATE VIRTUAL TABLE passages USING fts5(body, session UNINDEXED, position UNINDEXED, tokenize='porter unicode61')")
      Dir[File.join(dir, "*.txt")].sort.each { |path| load(path) }
    end

    def serve(input: $stdin, output: $stdout)
      input.each_line do |line|
        request = JSON.parse(line)
        next unless request["id"]

        output.puts JSON.generate(jsonrpc: "2.0", id: request["id"], result: respond(request))
        output.flush
      end
    end

    def search(query)
      terms = query.scan(/[[:alnum:]_]+/).map { |term| %("#{term}") }.join(" OR ")
      return "No keywords given." if terms.empty?

      format_rows(@db.query("SELECT * FROM passages WHERE passages MATCH ? ORDER BY rank LIMIT ?", terms, MAX_RESULTS))
    end

    def read(session, position)
      format_rows(@db.query("SELECT * FROM passages WHERE session = ? AND position BETWEEN ? AND ? ORDER BY position",
        session, position - 2, position + 2))
    end

    private

    def load(path)
      chunks(File.read(path)).each_with_index do |body, position|
        @db.execute("INSERT INTO passages VALUES (?, ?, ?)", body, File.basename(path, ".txt"), position)
      end
    end

    # Splits between turns where possible, and inside a turn that is too long.
    def chunks(text)
      text.split("\n\n").each_with_object([+""]) do |paragraph, out|
        out << +"" if !out.last.empty? && out.last.size + paragraph.size > CHUNK_CHARS
        out.last << paragraph << "\n\n"
      end
    end

    def format_rows(rows)
      rows = rows.to_a
      return "No matches." if rows.empty?

      rows.map { |r| "[session #{r[:session]}, position #{r[:position]}]\n#{r[:body].strip}" }.join("\n\n---\n\n")
    end

    def respond(request)
      case request["method"]
      when "initialize"
        {protocolVersion: "2025-06-18", capabilities: {tools: {}}, serverInfo: {name: "history", version: "0"}}
      when "tools/list" then {tools: TOOLS}
      when "tools/call"
        args = request.dig("params", "arguments") || {}
        text = (request.dig("params", "name") == "search_history") ? search(args["query"].to_s) : read(args["session"], args["position"].to_i)
        {content: [{type: "text", text: text}]}
      else {}
      end
    end
  end
end

Replay::HistoryServer.new(ARGV.fetch(0)).serve if $PROGRAM_NAME == __FILE__
