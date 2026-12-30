# frozen_string_literal: true

require "json"
require "time"

module Replay
  # Finds past interactive Claude Code sessions and reads their conversation.
  class Sessions
    Session = Data.define(:id, :path, :project_path, :date, :conversation)

    MIN_USER_TURNS = 5
    # A session still being written would leak this evaluation into itself.
    SETTLED_SECONDS = 3600

    def initialize(root: File.expand_path("~/.claude/projects"))
      @root = root
    end

    # @return [Array<Session>] newest first
    def all
      Dir[File.join(@root, "*", "*.jsonl")]
        .select { |path| Time.now - File.mtime(path) > SETTLED_SECONDS }
        .filter_map { |path| load(path) }
        .sort_by(&:date).reverse
    end

    private

    def load(path)
      raw = File.read(path, encoding: "UTF-8").scrub
      return if raw.include?('"entrypoint":"sdk-cli"')

      project_path = raw[/"cwd":"([^"]+)"/, 1]
      return unless project_path && File.directory?(File.join(project_path, ".git"))

      conversation = ClaudeMemory::Ingest::ConversationText.extract(raw)
      return if conversation.scan(/^User: /).size < MIN_USER_TURNS

      Session.new(id: File.basename(path, ".jsonl"), path: path, project_path: project_path,
        date: File.mtime(path).utc.iso8601, conversation: conversation)
    end
  end
end
