# frozen_string_literal: true

source "https://rubygems.org"

# Specify your gem's dependencies in claude_memory.gemspec
gemspec

gem "irb"

# Older versions have open advisories, including the psych that ships with Ruby
# 4.0.10. Without this line that one loads, and bundler-audit doesn't see it.
gem "psych", ">= 5.5.4"

gem "rake", "~> 13.0"

gem "rspec", "~> 3.0"
gem "parallel_tests"

gem "standard", "~> 1.3"

gem "lefthook", "~> 2.1"

gem "fastembed", group: [:development, :test]
