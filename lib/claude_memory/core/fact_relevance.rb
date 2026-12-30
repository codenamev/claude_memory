# frozen_string_literal: true

module ClaudeMemory
  module Core
    # Orders facts found through full-text search of their sources.
    #
    # A source can hold one fact or every fact saved in a session. When it holds
    # one, the source's rank is the fact's rank. The more facts share it, the
    # less that rank says about any of them, and the more each fact's own text
    # decides (BM25). Pure function: no I/O.
    module FactRelevance
      K1 = 1.2
      B = 0.75
      MIN_TOKEN_LENGTH = 2
      SUFFIXES = /(?:ing|ed|es|s)\z/

      module_function

      # @param facts_by_source [Array<Array<Hash>>] facts per source, best source
      #   first; facts have :id, :subject_name (or :subject), :predicate, :object_literal
      # @param query [String]
      # @return [Array<Array(Hash, Float)>] facts with scores, best first
      def rank(facts_by_source, query)
        facts = facts_by_source.flatten(1).uniq { |fact| fact[:id] }
        own = text_scores(facts, query)

        scores = Hash.new(0.0)
        facts_by_source.each_with_index do |group, position|
          share = 1.0 / group.size
          group.each do |fact|
            combined = share / (position + 1) + (1 - share) * own[fact[:id]]
            scores[fact[:id]] = [scores[fact[:id]], combined].max
          end
        end

        facts.each_with_index
          .sort_by { |fact, index| [-scores[fact[:id]], index] }
          .map { |fact, _index| [fact, scores[fact[:id]]] }
      end

      # @return [Hash{Integer => Float}] fact id to BM25 score, scaled so the best is 1
      def text_scores(facts, query)
        documents = facts.to_h { |fact| [fact[:id], tokens(fact.values_at(:subject_name, :predicate, :object_literal).join(" "))] }
        weights = term_weights(tokens(query).uniq, documents.values)
        average = [documents.values.sum(&:size) / [documents.size, 1].max.to_f, 1].max
        raw = documents.transform_values { |document| score(document, weights, average) }
        best = raw.values.max.to_f

        raw.transform_values { |value| best.positive? ? value / best : 0.0 }
      end

      # Rare terms among the candidates count for more.
      def term_weights(terms, documents)
        terms.to_h do |term|
          containing = documents.count { |document| document.include?(term) }
          [term, Math.log(1 + (documents.size - containing + 0.5) / (containing + 0.5))]
        end
      end

      def score(document, weights, average)
        counts = document.tally
        weights.sum(0.0) do |term, weight|
          count = counts.fetch(term, 0)
          weight * count * (K1 + 1) / (count + K1 * (1 - B + B * document.size / average))
        end
      end

      def tokens(text)
        text.to_s.downcase.scan(/[[:alnum:]]+/).filter_map do |word|
          next if word.size < MIN_TOKEN_LENGTH

          (word.size > 4) ? word.sub(SUFFIXES, "") : word
        end
      end
    end
  end
end
