# frozen_string_literal: true

require "json"

module ClaudeMemory
  module Ingest
    # Finds the rest of a private turn at the start of newly read transcript.
    #
    # A hook can run between a private message and the reply to it. The message
    # is then already skipped, and the reply arrives later with no tag on it.
    module PrivateTurn
      module_function

      # @param delta [String] whole transcript lines read from offset
      # @param path [String] the transcript
      # @param offset [Integer] bytes read before delta
      # @param tags [Array<String>] names of tags that make a turn private
      # @return [String] delta from the next prompt on, or all of it when the
      #   turn it continues is not private
      def drop_rest(delta, path:, offset:, tags:)
        return delta unless continues_private?(path, offset, tags)

        delta.lines.drop_while { |line| prompt(line).nil? }.join
      end

      def continues_private?(path, offset, tags)
        return false unless offset.positive? && offset <= File.size(path)

        text = last_prompt(File.binread(path, offset))
        !text.nil? && tags.any? { |tag| text.include?("<#{tag}>") }
      end

      # Reads backwards, so a long transcript is parsed only to its last prompt.
      def last_prompt(raw)
        finish = raw.bytesize
        while finish.positive?
          start = (finish > 1) ? (raw.rindex("\n", finish - 2) || -1) + 1 : 0
          text = prompt(raw.byteslice(start, finish - start).force_encoding(Encoding::UTF_8))
          return text if text

          finish = start
        end
      end

      # @return [String, nil] what a person typed, or nil for any other line
      def prompt(line)
        record = JSON.parse(line.scrub)
        return unless record.is_a?(Hash)

        spoken = ConversationText.from_record(record)
        spoken if spoken&.start_with?("User: ") && !ConversationText.machine_written?(record, spoken)
      rescue JSON::ParserError
        nil
      end
    end
  end
end
