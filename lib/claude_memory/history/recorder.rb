# frozen_string_literal: true

module ClaudeMemory
  module History
    # Writes sessions to an Archive: the current one as it grows, and older ones
    # from transcripts on disk or, when those are gone, from the database.
    class Recorder
      SOURCE = "claude_code"
      DAY = /\A--- (\d{4}-\d{2}-\d{2}) ---/

      # @param archive [Archive]
      def initialize(archive)
        @archive = archive
      end

      # Adds what was said since the last call.
      # @param transcript_path [String]
      # @param session_id [String]
      # @return [Integer] characters added
      def record(transcript_path, session_id: File.basename(transcript_path, ".jsonl"))
        @archive.update { |state| add_transcript(state, session_id, transcript_path) }
      end

      # Imports sessions not recorded yet, newest first.
      # @param transcript_dirs [Array<String>] folders of transcripts
      # @param store [Store::SQLiteStore, nil] database holding older sessions
      # @param seconds [Numeric, nil] stop after this long; nil runs to the end
      # @return [Hash] :imported sessions, and whether the import is :complete
      def backfill(transcript_dirs:, store: nil, seconds: nil)
        deadline = seconds && now + seconds
        imported = 0
        @archive.update do |state|
          pending(state, transcript_dirs, store).each do |session_id, path|
            break if deadline && now >= deadline

            path ? add_transcript(state, session_id, path) : add_stored(state, session_id, store)
            imported += 1
          end
          {imported: imported, complete: pending(state, transcript_dirs, store).empty?}
        end
      end

      private

      # @return [Hash{String => String, nil}] session id to transcript path, or
      #   nil when only the database still has the session
      def pending(state, transcript_dirs, store)
        on_disk = transcript_dirs.uniq.flat_map { |dir| Dir[File.join(dir, "*.jsonl")] }
          .sort_by { |path| -File.mtime(path).to_f }
          .to_h { |path| [File.basename(path, ".jsonl"), path] }
        stored = store ? stored_sessions(store).to_h { |id| [id, nil] } : {}

        on_disk.merge(stored) { |_id, path, _| path }.except(*state.keys)
      end

      def stored_sessions(store)
        store.content_items.where(source: SOURCE).exclude(session_id: nil)
          .group(:session_id).order(Sequel.desc(Sequel.function(:max, :id))).select_map(:session_id)
      end

      def add_transcript(state, session_id, path)
        progress = state[session_id] || {"offset" => 0}
        raw, offset = whole_lines(path, progress["offset"])
        write(state, session_id, progress.merge("offset" => offset), [raw])
      end

      def add_stored(state, session_id, store)
        ids = store.content_items.where(source: SOURCE, session_id: session_id).order(:id).select_map(:id)
        pieces = ids.lazy.map { |id| store.content_items.where(id: id).get(:raw_text) }
        write(state, session_id, {"offset" => 0}, pieces,
          started: -> { store.content_items.where(id: ids.first).get(:occurred_at).to_s[0, 10] })
      end

      def write(state, session_id, progress, pieces, started: -> { Time.now.utc.strftime("%Y-%m-%d") })
        conversation = Conversation.new(progress)
        written = pieces.sum do |raw|
          text = conversation.read(raw)
          next 0 if text.empty? || conversation.headless

          progress["file"] ||= "#{text[DAY, 1] || started.call}-#{session_id[0, 8]}.txt"
          @archive.append(progress["file"], text)
          text.size
        end
        state[session_id] = progress.merge(conversation.state)
        written
      end

      # A transcript is written while it is read, so its last line may be partial.
      def whole_lines(path, offset)
        offset = 0 if offset > File.size(path)
        raw = File.binread(path, nil, offset).to_s
        complete = raw.byteslice(0, (raw.rindex("\n") || -1) + 1)
        [complete.force_encoding(Encoding::UTF_8), offset + complete.bytesize]
      end

      def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
