# frozen_string_literal: true

module Replay
  # Grades an answer against the reference without knowing which condition
  # produced it.
  class Grader
    VERDICTS = %w[correct partial wrong abstained].freeze
    SCHEMA = {type: "object", required: %w[verdict reason], properties: {
      verdict: {type: "string", enum: VERDICTS}, reason: {type: "string"}
    }}.freeze

    PROMPT = <<~TEXT
      Grade an answer against a reference. Judge meaning, not wording.

      - correct: states the reference answer; extra detail is fine if it does not contradict it
      - partial: states part of the reference answer and nothing false
      - wrong: contradicts the reference, or confidently states something else
      - abstained: says it does not know, or gives no answer

      Question: %<question>s
      Reference answer: %<reference>s
      Supporting quote: %<evidence>s

      <answer>
      %<answer>s
      </answer>
    TEXT

    def initialize(model:, dir:)
      @model = model
      @dir = dir
    end

    def grade(question, answer)
      prompt = format(PROMPT, question: question["question"], reference: question["answer"],
        evidence: question["evidence"], answer: answer)
      Claude.ask(prompt, model: @model, dir: @dir,
        args: ["--safe-mode", "--tools", "", "--json-schema", JSON.generate(SCHEMA)])
    end
  end
end
