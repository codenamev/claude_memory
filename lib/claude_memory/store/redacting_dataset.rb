# frozen_string_literal: true

module ClaudeMemory
  module Store
    # Redacts credentials from every string written through Sequel, so no caller
    # has to remember to. Extends all datasets of a store's connection.
    #
    # Raw SQL bypasses it: LexicalFTS#index_content_item redacts for itself.
    module RedactingDataset
      def insert(*values)
        super(*values.map { |value| redact_values(value) })
      end

      def update(values = {})
        super(redact_values(values))
      end

      def import(columns, values, opts = {})
        values = values.map { |row| redact_values(row) } if values.is_a?(Array)
        super
      end

      private

      def redact_values(values)
        case values
        when String then Core::SecretRedactor.redact(values)
        when Hash then values.transform_values { |value| redact_string(value) }
        when Array then values.map { |value| redact_string(value) }
        else values
        end
      end

      def redact_string(value) = value.is_a?(String) ? Core::SecretRedactor.redact(value) : value
    end
  end
end
