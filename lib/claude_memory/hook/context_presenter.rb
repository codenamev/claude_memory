# frozen_string_literal: true

module ClaudeMemory
  module Hook
    # Pure presentation for SessionStart context injection. Turns
    # already-fetched rows (facts, observations) into the markdown section
    # strings that ContextInjector assembles and joins.
    #
    # No I/O, no StoreManager, no Configuration — every method is a data → string
    # transform, so the exact injected text can be unit-tested directly.
    # ContextInjector remains the imperative shell that fetches and delegates.
    module ContextPresenter
      module_function

      # A titled bullet list, or nil when there's nothing to show.
      def section(title, items)
        items = items.compact.uniq
        return nil if items.empty?

        lines = ["## #{title}"]
        items.each { |item| lines << "- #{item}" }
        lines.join("\n")
      end

      # One fact rendered as "subject.predicate = object" (or bare object),
      # with a staleness marker appended when applicable. Returns nil when the
      # fact can't produce a line.
      def fact_line(fact, stale_threshold_days:)
        return nil unless fact

        subject = fact[:subject_name] || fact[:subject_entity_id]
        predicate = fact[:predicate]
        object = fact[:object_literal]

        line = if subject && predicate && object
          "#{subject}.#{predicate} = #{object}"
        elsif object
          object.to_s
        end
        return nil unless line

        marker = Recall::StalenessAnnotator.marker_for(fact, threshold_days: stale_threshold_days)
        marker ? "#{line}  #{marker}" : line
      end

      def observation_reflection(candidates)
        lines = [
          "## Observation Reflection",
          "",
          "**Promote:** these observations have recurred enough to be worth committing",
          "as facts (corroboration gate passed). For each that represents a stable truth,",
          "call `memory.promote_observation(observation_id, predicate, object)` — embed a",
          "reason in the object (\"… because …\", \"… so that …\"). Skip noise / already-captured.",
          "",
          "**Consolidate:** if several observations in the log above (by `#id`) describe the",
          "same thing in different words, merge them with",
          "`memory.consolidate_observations(from_ids: […], body: \"<synthesis>\")`. Their",
          "corroboration combines, which can tip the merged observation past the promotion gate."
        ]

        candidates.each do |obs|
          lines << ""
          lines << "- [obs ##{obs[:id]} ×#{obs[:corroboration_count]}] #{obs[:body]}"
        end

        lines.join("\n")
      end
    end
  end
end
