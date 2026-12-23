# frozen_string_literal: true

module ClaudeMemory
  module Embeddings
    # Null provider used when the configured provider's gem cannot be loaded.
    # Returns no vector at all, so callers skip vector search instead of
    # comparing against an index built by a different model.
    class UnavailableProvider
      def name = "unavailable"

      def dimensions = nil

      def generate(_text) = nil
    end
  end
end
