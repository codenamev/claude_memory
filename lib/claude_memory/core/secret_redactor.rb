# frozen_string_literal: true

module ClaudeMemory
  module Core
    # Replaces credentials in text with a marker such as [REDACTED:github-token].
    #
    # Best effort: it recognises common key formats and values assigned to names
    # like API_KEY or password. It cannot recognise a secret that looks like
    # ordinary text. Works on plain text and on JSON with escaped quotes, never
    # introduces characters that would break JSON, and leaves redacted text alone.
    # Pure function: no I/O.
    module SecretRedactor
      # Raise when patterns change, so stored text is scanned again.
      VERSION = 1

      KEY_FORMATS = {
        "private-key" => /-----BEGIN [A-Z ]{0,20}PRIVATE KEY-----.{20,8000}?-----END [A-Z ]{0,20}PRIVATE KEY-----/m,
        "anthropic-key" => /\bsk-ant-[A-Za-z0-9_-]{20,}/,
        "stripe-key" => /\b[sr]k_(?:live|test)_[A-Za-z0-9]{16,}/,
        "openai-key" => /\bsk-(?=[A-Za-z_-]*\d)[A-Za-z0-9_-]{32,}/,
        "github-token" => /\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{40,})/,
        "gitlab-token" => /\bglpat-[A-Za-z0-9_-]{20,}/,
        "aws-key" => /\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/,
        "google-key" => /\bAIza[0-9A-Za-z_-]{35}/,
        "slack-token" => /\bxox[abeoprs]-[A-Za-z0-9-]{10,}/,
        "npm-token" => /\bnpm_[A-Za-z0-9]{36}/,
        "rubygems-key" => /\brubygems_[a-f0-9]{48}/,
        "huggingface-token" => /\bhf_[A-Za-z0-9]{30,}/,
        "sendgrid-key" => /\bSG\.[A-Za-z0-9_-]{16,}\.[A-Za-z0-9_-]{16,}/,
        "cerebras-key" => /\bcsk-[A-Za-z0-9]{32,}/,
        "context7-key" => /\bctx7sk-[A-Za-z0-9-]{20,}/,
        "age-key" => /\bAGE-SECRET-KEY-1[A-Z0-9]{50,}/,
        "jwt" => /\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/
      }.freeze

      # A value counts only with a letter and a digit, which spares code such as
      # `API_KEY = ENV.fetch(...)`, `password: password`, and `MAX_TOKENS=4096`.
      MIXED = /(?=[^\s"'\\]*\d)(?=[^\s"'\\]*[A-Za-z])/

      # Each keeps the text before the secret (group 1), and starts at a literal
      # word so that scanning large transcripts stays fast.
      ASSIGNMENTS = {
        "url-password" => %r{(\b[a-z][a-z0-9+.-]{1,20}://[^/\s:@"'\\]{0,100}:)[^/\s:@"'\\$<>{}*\[\]?#]{3,}(?=@)},
        "bearer-token" => %r{(\bBearer\s+)#{MIXED}[A-Za-z0-9._~+/-]{20,}=*}i,
        "secret" => /((?:KEY|TOKEN|SECRET|PASSWORD|PASSWD|PASSPHRASE|CREDENTIALS?)(?:_[A-Z0-9]+)?\\*["']?\s?[=:]\s?\\*["']?)#{MIXED}[^\s"'\\$<>{}()\[\],;&|]{8,}/,
        "secret-value" => /((?:password|passwd|secret|api_?key|access_token|auth_token|refresh_token|private_key|secret_key_base)\\*["']?\s*(?:=>|[:=])\s*\\*["'])#{MIXED}[^\s"'\\$<>{}\[\]]{8,}(?=\\*["'])/i
      }.freeze

      # Tried one by one: a union of these is several times slower.
      PATTERNS = KEY_FORMATS.values + ASSIGNMENTS.values

      module_function

      # @param text [String, nil]
      # @return [String, nil] the same object when there is nothing to redact
      def redact(text)
        return text unless text.is_a?(String)

        original = readable(text)
        redacted = KEY_FORMATS.reduce(original) do |result, (kind, pattern)|
          result.match?(pattern) ? result.gsub(pattern, "[REDACTED:#{kind}]") : result
        end
        redacted = ASSIGNMENTS.reduce(redacted) do |result, (kind, pattern)|
          result.match?(pattern) ? result.gsub(pattern) { "#{$1}[REDACTED:#{kind}]" } : result
        end
        redacted.equal?(original) ? text : redacted
      end

      def secret?(text)
        return false unless text.is_a?(String)

        candidate = readable(text)
        PATTERNS.any? { |pattern| candidate.match?(pattern) }
      end

      # Text read as binary, or cut inside a character, must not slip through.
      def readable(text)
        return text if text.valid_encoding? && text.encoding != Encoding::BINARY

        text.dup.force_encoding(Encoding::UTF_8).scrub
      end
    end
  end
end
