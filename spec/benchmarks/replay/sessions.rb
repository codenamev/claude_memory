# frozen_string_literal: true

require "json"
require "time"

module Replay
  # Finds past interactive Claude Code sessions and reads their conversation.
  class Sessions
    Session = Data.define(:id, :raw, :project_path, :date, :conversation, :deleted) do
      def initialize(deleted: false, **rest) = super
    end

    MIN_USER_TURNS = 5
    TIMESTAMP = /"timestamp":"([^"]+)"/
    # A session still being written would leak this evaluation into itself.
    SETTLED_SECONDS = 3600

    # @param cutoff [String, nil] ISO 8601 time; later records are ignored, so
    #   repeated runs see the same conversations
    def initialize(root: File.expand_path("~/.claude/projects"), cutoff: nil)
      @root = root
      @cutoff = cutoff
    end

    # @return [Array<Session>] newest first
    def all
      Dir[File.join(@root, "*", "*.jsonl")]
        .filter_map { |path| load(path) }
        .select { |session| settled?(session) }
        .sort_by(&:date).reverse
    end

    # Sessions whose transcript Claude Code has deleted, read from the
    # claude_memory databases that still hold them.
    # @return [Array<Session>] newest first
    def deleted
      live = Dir[File.join(@root, "*", "*.jsonl")].map { |path| File.basename(path, ".jsonl") }
      Dir[File.expand_path("~/src/*/.claude/memory.sqlite3")].flat_map { |path| stored(path, live) }
        .select { |session| settled?(session) }.sort_by(&:date).reverse
    end

    private

    def stored(db_path, live)
      project_path = File.dirname(db_path, 2)
      return [] unless File.exist?(File.join(project_path, ".git"))

      store = ClaudeMemory::Store::SQLiteStore.new(db_path)
      items = store.content_items.where(source: "claude_code").exclude(session_id: nil)
      (items.select_group(:session_id).select_map(:session_id) - live).filter_map do |id|
        raw = items.where(session_id: id).order(:id).select_map(:raw_text).join("\n")
        reader = ClaudeMemory::History::Conversation.new
        conversation = reader.read(raw)
        date = raw.scan(TIMESTAMP).flatten.max
        next if reader.headless || date.nil? || conversation.scan(/^User: /).size < MIN_USER_TURNS

        Session.new(id: id, raw: raw, project_path: project_path, date: date, conversation: conversation, deleted: true)
      end
    ensure
      store&.close
    end

    def settled?(session)
      now = @cutoff ? Time.parse(@cutoff) : Time.now
      now - Time.parse(session.date) > SETTLED_SECONDS
    end

    def load(path)
      raw = records(path)
      return if raw.include?('"entrypoint":"sdk-cli"')

      project_path = raw[/"cwd":"([^"]+)"/, 1]
      return unless project_path && File.directory?(File.join(project_path, ".git"))

      conversation = ClaudeMemory::Ingest::ConversationText.extract(raw)
      return if conversation.scan(/^User: /).size < MIN_USER_TURNS

      Session.new(id: File.basename(path, ".jsonl"), raw: raw, project_path: project_path,
        date: raw.scan(TIMESTAMP).flatten.max, conversation: conversation)
    end

    def records(path)
      lines = File.readlines(path, encoding: "UTF-8").map(&:scrub)
      lines = lines.reject { |line| (time = line[TIMESTAMP, 1]) && time > @cutoff } if @cutoff
      lines.join
    end
  end
end
