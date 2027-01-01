# frozen_string_literal: true

require "spec_helper"
require "json"

# Sample credentials are assembled at run time so that this file holds none.
RSpec.describe ClaudeMemory::Core::SecretRedactor do
  def redact(text) = described_class.redact(text)

  filler = "aB3" * 20

  {
    "anthropic-key" => "sk-ant-api03-#{filler}",
    "openai-key" => "sk-proj-#{filler}",
    "stripe-key" => "sk_live_#{filler[0, 24]}",
    "github-token" => "ghp_#{filler[0, 36]}",
    "aws-key" => "AKIA#{"A1B2" * 4}",
    "google-key" => "AIza#{filler[0, 35]}",
    "slack-token" => "xoxb-#{filler[0, 24]}",
    "cerebras-key" => "csk-#{filler[0, 48]}",
    "context7-key" => "ctx7sk-#{filler[0, 36]}",
    "jwt" => "eyJ#{filler[0, 20]}.eyJ#{filler[0, 20]}.#{filler[0, 20]}",
    "private-key" => "-----BEGIN RSA PRIVATE KEY-----\\n#{filler}\\n-----END RSA PRIVATE KEY-----"
  }.each do |kind, secret|
    it "removes a #{kind} from the middle of text" do
      expect(redact("before #{secret} after")).to eq("before [REDACTED:#{kind}] after")
    end
  end

  # What published this project's own keys: a process listing with its environment.
  it "removes every key from a printed environment, whatever its variable is called" do
    dump = "30724 rake ANTHROPIC_API_KEY=sk-ant-api03-#{filler} EDITOR=vim MISSPELLED_EKY=ctx7sk-#{filler[0, 36]} GITHUB_API_TOKEN=ghp_#{filler[0, 36]}"
    expect(redact(dump)).to eq("30724 rake ANTHROPIC_API_KEY=[REDACTED:anthropic-key] EDITOR=vim " \
      "MISSPELLED_EKY=[REDACTED:context7-key] GITHUB_API_TOKEN=[REDACTED:github-token]")
  end

  it "removes unknown secrets by the name they are assigned to" do
    expect(redact("DB_PASSWORD=hunter2abc")).to eq("DB_PASSWORD=[REDACTED:secret]")
    expect(redact("postgres://app:s3cr3t@db/x")).to eq("postgres://app:[REDACTED:url-password]@db/x")
    expect(redact("Authorization: Bearer #{filler[0, 30]}")).to eq("Authorization: Bearer [REDACTED:bearer-token]")
  end

  it "keeps JSON valid at any depth of escaping" do
    nested = JSON.generate(output: JSON.generate(password: "hunter2xyz9", next: "kept"))
    inner = JSON.parse(JSON.parse(redact(nested))["output"])
    expect(inner).to eq("password" => "[REDACTED:secret-value]", "next" => "kept")
  end

  it "leaves ordinary code and prose alone, returning the same object" do
    ['API_KEY = ENV.fetch("X")', "password: password", "MAX_TOKENS=4096", "http://localhost:3000/a@b",
      "http://localhost:3000?user=a@b.com", "the secret is to test first", "a" * 40, ""].each do |text|
      expect(redact(text)).to equal(text)
    end
  end

  it "does not redact twice" do
    once = redact("API_TOKEN=abc123def456 and sk-ant-api03-#{filler}")
    expect(redact(once)).to equal(once)
  end

  it "does NOT let binary or invalid text through unchecked" do
    secret = "sk-ant-api03-#{filler}"
    expect(redact("x #{secret}".b)).to eq("x [REDACTED:anthropic-key]")
    expect(redact("\xFF #{secret}")).to include("[REDACTED:anthropic-key]")
  end

  it "passes through anything that is not a string" do
    expect([nil, 5].map { |value| redact(value) }).to eq([nil, 5])
  end
end
