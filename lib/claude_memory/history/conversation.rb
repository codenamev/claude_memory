# frozen_string_literal: true

require "json"

module ClaudeMemory
  module History
    # Turns transcript records into the text kept in a history file: what the
    # user and Claude said, dated, without credentials or private turns.
    #
    # Keeps state between calls, because a transcript arrives in pieces.
    class Conversation
      # A tagged message is left out together with the reply to it.
      PRIVATE_TAGS = /<(?:private|no-memory|#{ClaudeMemory::SELF_CONTEXT_MARKER})>/
      HEADLESS = "sdk-cli"
      # Notices from the harness that older transcripts do not label as such.
      NOTICES = /\AUser: (?:<(?:task-notification|agent-message|system-reminder|local-command|bash-stdout|bash-stderr|command-)|Another Claude session sent|\[SYSTEM NOTIFICATION|\[Request interrupted)/
      # Stored transcripts older than 30 days have been reduced to this form.
      EXTRACTED = /\A(?:User|Claude): /

      # @return [Boolean] whether the session was started by a script
      attr_reader :headless

      # @param state [Hash] what #state returned for the previous piece
      def initialize(state = {})
        @day = state["day"]
        @private = state["private"] || false
        @headless = state["headless"] || false
        @seen = Set.new
      end

      # @param raw [String] transcript JSONL holding whole lines, or plain
      #   conversation text that was already extracted
      # @return [String] text to append, empty when nothing new was said
      def read(raw)
        raw = raw.to_s.scrub
        return "#{clean(raw)}\n\n" if raw.match?(EXTRACTED)

        raw.each_line.filter_map { |line| entry(line.strip) }.join
      end

      def state = {"day" => @day, "private" => @private, "headless" => @headless}

      private

      def entry(line)
        return if line.empty?

        record = JSON.parse(line)
        return unless record.is_a?(Hash)

        @headless ||= record["entrypoint"] == HEADLESS
        spoken = Ingest::ConversationText.from_record(record)
        return if spoken.nil? || machine_written?(record, spoken) || repeated?(record)

        @private = spoken.match?(PRIVATE_TAGS) if spoken.start_with?("User: ")
        return if @private

        text = clean(spoken)
        "#{heading(record["timestamp"])}#{text}\n\n" unless text.empty?
      rescue JSON::ParserError
        nil # A damaged record. Keeping raw JSON would make the file hard to search.
      end

      # Notices from the harness arrive as user messages.
      def machine_written?(record, spoken)
        origin = record["origin"]
        spoken.match?(NOTICES) || (origin.is_a?(Hash) && !["human", nil].include?(origin["kind"]))
      end

      # Stored transcripts can overlap.
      def repeated?(record)
        record["uuid"] && !@seen.add?(record["uuid"])
      end

      def clean(spoken)
        text = Core::SecretRedactor.redact(Ingest::ContentSanitizer.strip_tags(spoken)).strip
        text.match?(/\A(?:User|Claude):\z/) ? "" : text
      end

      # Plans change, so a reader needs to see which statement is newer.
      def heading(timestamp)
        day = timestamp.to_s[/\A\d{4}-\d{2}-\d{2}/]
        return if day.nil? || day == @day

        @day = day
        "--- #{day} ---\n\n"
      end
    end
  end
end
