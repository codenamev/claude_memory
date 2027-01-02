# frozen_string_literal: true

require "json"

module ClaudeMemory
  module Ingest
    # Reduces raw transcript JSONL to what the user and Claude said to each
    # other, dropping tool output, thinking, subagent turns, and harness records.
    #
    # Lines that are not valid JSON are kept as they are: losing conversation is
    # worse than keeping an unreadable line.
    module ConversationText
      SPEAKERS = {"user" => "User", "assistant" => "Claude"}.freeze
      # Notices from the harness that older transcripts do not label as such.
      NOTICES = /\AUser: (?:<(?:task-notification|agent-message|system-reminder|local-command|bash-stdout|bash-stderr|command-)|Another Claude session sent|\[SYSTEM NOTIFICATION|\[Request interrupted)/

      module_function

      # @param raw_text [String] transcript JSONL, or already-plain text
      # @return [String] the conversation, empty when nothing was said
      def extract(raw_text)
        raw_text.to_s.scrub.each_line.filter_map { |line| spoken(line.strip) }.join("\n\n")
      end

      def spoken(line)
        return nil if line.empty?

        record = JSON.parse(line)
        record.is_a?(Hash) ? from_record(record) : line
      rescue JSON::ParserError
        line
      end

      def from_record(record)
        return queued_prompt(record) if record["type"] == "attachment"

        speaker = SPEAKERS[record["type"]]
        return nil if speaker.nil? || record["isMeta"] || record["isSidechain"]

        text = message_text(record["message"])
        text.empty? ? nil : "#{speaker}: #{text}"
      end

      # Notices from the harness arrive as user messages.
      def machine_written?(record, spoken)
        origin = record["origin"]
        spoken.match?(NOTICES) || (origin.is_a?(Hash) && !["human", nil].include?(origin["kind"]))
      end

      # A prompt typed while Claude was working is stored as an attachment.
      def queued_prompt(record)
        attachment = record["attachment"]
        return nil unless attachment.is_a?(Hash) && attachment["type"] == "queued_command"

        prompt = attachment["prompt"]
        (prompt.is_a?(String) && !prompt.strip.empty?) ? "User: #{prompt.strip}" : nil
      end

      def message_text(message)
        content = message.is_a?(Hash) ? message["content"] : nil
        return content.strip if content.is_a?(String)

        Array(content)
          .filter_map { |block| block["text"] if block.is_a?(Hash) && block["type"] == "text" }
          .join("\n").strip
      end
    end
  end
end
