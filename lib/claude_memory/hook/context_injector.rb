# frozen_string_literal: true

module ClaudeMemory
  module Hook
    # Generates context for SessionStart hook injection.
    # Lists the newest decisions, conventions, and architecture facts from both
    # databases. Sections are selected by predicate, not by text search: a search
    # for "decision" returns whatever facts share a transcript with that word.
    # Stack facts (uses_*) are left out because Claude can read the repository.
    class ContextInjector
      MAX_FACTS_PER_SECTION = 5
      MAX_OBSERVATIONS = 10
      MAX_PROMOTION_CANDIDATES = 5

      FRESH_SESSION_SOURCES = %w[startup resume clear].freeze

      # Section title => predicates, in injection order.
      SECTIONS = {
        "Decisions" => %w[decision],
        "Conventions" => %w[convention],
        "Architecture" => %w[architecture]
      }.freeze

      # Fact IDs and subjects that `generate_context` injected on the most recent
      # call. Both are empty until `generate_context` has been invoked. Populated
      # in call order (decisions → conventions → architecture) so benchmark
      # harnesses can attribute sections if they care.
      #
      # emitted_facts_by_scope groups the IDs by the DB they came from
      # ({"project" => [...], "global" => [...]}) so telemetry can resolve
      # each fact from the correct store. Fact IDs autoincrement per-DB,
      # so a bare ID without scope is ambiguous.
      attr_reader :emitted_fact_ids, :emitted_subjects, :emitted_facts_by_scope,
        :emitted_observation_count

      def initialize(manager, source: nil, stale_threshold_days: nil, config: Configuration.new)
        @manager = manager
        @source = source
        @config = config
        @stale_threshold_days = stale_threshold_days
        @emitted_fact_ids = []
        @emitted_subjects = []
        @emitted_facts_by_scope = Hash.new { |h, k| h[k] = [] }
        @emitted_observation_count = 0
      end

      def generate_context
        @emitted_fact_ids = []
        @emitted_subjects = []
        @emitted_facts_by_scope = Hash.new { |h, k| h[k] = [] }
        @emitted_observation_count = 0
        sections = SECTIONS.filter_map do |title, predicates|
          ContextPresenter.section(title, fetch(predicates))
        end

        history = fetch_history
        sections << history if history

        # The episodic observation log. Newest-first; only 🔴 carries a marker.
        observations = fetch_observations(MAX_OBSERVATIONS)
        @emitted_observation_count = observations.size
        obs_section = Observe::ObservationsRenderer.render(observations)
        sections << obs_section if obs_section

        if fresh_session?
          promotion = fetch_promotion_candidates(MAX_PROMOTION_CANDIDATES)
          sections << ContextPresenter.observation_reflection(promotion) if promotion.any?
        end

        return nil if sections.empty?

        sections.join("\n")
      end

      # Reflection-only context for PreCompact (context pressure) — just the
      # promote/consolidate instructions for corroborated/related observations.
      # PreCompact is the analog of Mastra's token-threshold reflection trigger;
      # at compaction we nudge the Claude-as-reflector pass rather than
      # re-inject the full snapshot (which would add tokens as the window fills).
      # @return [String, nil]
      def reflection_context
        candidates = fetch_promotion_candidates(MAX_PROMOTION_CANDIDATES)
        return nil if candidates.empty?

        ContextPresenter.observation_reflection(candidates)
      end

      private

      def fresh_session?
        @source.nil? || FRESH_SESSION_SOURCES.include?(@source)
      end

      def fetch(predicates)
        results = Shortcuts.collect_facts(@manager, predicates, MAX_FACTS_PER_SECTION)
        results.filter_map do |r|
          fact = r[:fact]
          next unless fact
          formatted = ContextPresenter.fact_line(fact, stale_threshold_days: stale_threshold_days)
          next unless formatted
          if fact[:id]
            @emitted_fact_ids << fact[:id]
            scope_key = (r[:source] || fact[:scope] || "project").to_s
            @emitted_facts_by_scope[scope_key] << fact[:id]
          end
          subject = fact[:subject_name] || fact[:subject_entity_id]
          @emitted_subjects << subject.to_s if subject
          formatted
        end
      rescue => e
        ClaudeMemory.logger.debug("ContextInjector#fetch(#{predicates.join(", ")}) failed: #{e.message}")
        []
      end

      def stale_threshold_days
        @stale_threshold_days ||= Configuration.new.injection_stale_days
      end

      # Automatic semantic reflection (Phase 4): surface observations that have
      # been corroborated past the promotion threshold so Claude can promote
      # them to facts inline, this session, at no extra API cost.
      # Project store only: the reflection nudge renders bare `[obs #<id>]` and
      # `memory.promote_observation`/`consolidate_observations` default to the
      # project scope. Observation ids autoincrement *per-DB*, so mixing in
      # global-store candidates would route a promote call to the wrong DB.
      # Observations are written project-scoped on the ingest path today; if a
      # global observation writer is ever added, scope-tag the nudge line
      # (mirror @emitted_facts_by_scope) before broadening this.
      def fetch_promotion_candidates(limit)
        store = @manager.project_store
        return [] unless store

        store
          .promotion_candidates(min_corroboration: Domain::Observation::PROMOTION_THRESHOLD, limit: limit)
          .sort_by { |o| -(o[:corroboration_count] || 0) }
          .first(limit)
      rescue => e
        ClaudeMemory.logger.warn("ContextInjector#fetch_promotion_candidates failed: #{e.message}")
        []
      end

      def fetch_history
        store = @manager.project_store
        return unless store && @config.history_enabled?

        archive = History::Archive.for_database(store.db_path)
        History::Access.new(archive, session_dir: @config.session_dir).section if archive
      rescue SystemCallError => e
        ClaudeMemory.logger.warn("ContextInjector#fetch_history failed: #{e.message}")
        nil
      end

      def fetch_observations(limit)
        stores = []
        stores << @manager.project_store if @manager.project_store
        stores << @manager.global_store if @manager.global_store

        stores
          .flat_map { |s| s.recent_observations(limit: limit) }
          .sort_by { |o| o[:observed_at] || "" }
          .reverse
          .first(limit)
      rescue => e
        ClaudeMemory.logger.warn("ContextInjector#fetch_observations failed: #{e.message}")
        []
      end
    end
  end
end
