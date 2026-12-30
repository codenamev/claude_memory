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

    RECHECK_SCHEMA = {type: "object", required: %w[superseded reason], properties: {
      superseded: {type: "boolean"}, reason: {type: "string"}
    }}.freeze

    RECHECK_PROMPT = <<~TEXT
      An answer about a software project was graded wrong because it differs from the
      reference. Decide whether the reference is out of date instead.

      Past conversations are text files in the current directory, named by date. Search them.
      `superseded` is true only if a conversation shows the reference stopped being true and
      the answer states what replaced it. If you cannot find that evidence, it is false.

      Question: %<question>s
      Reference: %<reference>s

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

    # @return [Claude::Reply] structured {superseded:, reason:}
    def recheck(question, answer)
      prompt = format(RECHECK_PROMPT, question: question["question"], reference: question["answer"], answer: answer)
      Claude.ask(prompt, model: @model, dir: @dir,
        args: ["--safe-mode", "--tools", Claude::READ_ONLY_TOOLS, "--json-schema", JSON.generate(RECHECK_SCHEMA)])
    end
  end
end
