# frozen_string_literal: true

require "fileutils"
require "json"

module Replay
  # Prepares, for one project, the isolated workspaces each condition runs in.
  # Everything is copied: the real repository, notes, and databases are only read.
  class Arms
    NAMES = %w[none native memory history facts raw tool scale holdout product].freeze
    MEMORY_FILES = ["CLAUDE.md", "CLAUDE.local.md", "AGENTS.md", ".claude", ".mcp.json"].freeze
    # Evaluate the working tree, not the installed gem.
    ROOT = File.expand_path("../../..", __dir__)
    GENERATED = ".claude/rules/claude_memory.*"

    # The same pointer for every kind of extra material, so only the material
    # and how it is reached differ between conditions.
    NOTE = "Past conversations about this project are available %s. " \
      "Search them when a question may depend on something discussed before."

    # @param backfill [Backfill, nil] needed by the "facts" condition
    # @param pool [Array<Sessions::Session>] every project's sessions, for "scale" and "holdout"
    # @param root [String] empty directory outside any repository
    def initialize(project_path, root:, sessions:, pool: [], backfill: nil)
      @project_path = project_path
      @root = root
      @sessions = sessions
      @pool = pool
      @backfill = backfill
      @config_dir = File.expand_path("~/.claude")
    end

    # @param arms [Array<String>] conditions that will be run
    def prepare(arms = NAMES)
      clone("bare") { |dir| MEMORY_FILES.each { |name| FileUtils.rm_rf(File.join(dir, name)) } }
      clone("full") { |dir| FileUtils.rm_f(Dir[File.join(dir, GENERATED)]) }
      copy_notes
      prepare_memory if arms.include?("memory")
      prepare_facts if arms.include?("facts")
      prepare_product if arms.include?("product")
      write_history("history", @sessions)
      write_history("scale", @pool)
      copy_transcripts if arms.include?("raw")
      self
    end

    def dir(arm) = path({"none" => "bare", "product" => "installed"}.fetch(arm, "full"))

    # @param question [Hash, nil] needed by "holdout", which hides its session
    # @return [Array<String>] CLI flags for the condition
    def args(arm, question = nil)
      tools = ["--tools", Claude::READ_ONLY_TOOLS]
      return tools + ["--safe-mode"] if arm == "none"

      return tools + installed if arm == "product"

      tools + native + extra(arm, question)
    end

    # Builds one folder per question, so call it before running in parallel.
    def hold_out(question)
      write_history(holdout_name(question), @pool.reject { |s| s.id == question["session"] })
    end

    private

    def extra(arm, question)
      case arm
      when "native" then []
      when "memory" then claude_memory("project", "config") + system_prompt(@injected)
      when "facts"
        claude_memory("backfilled", "backfilled-config") +
          system_prompt("#{format(NOTE, "as facts through the memory tools (memory.recall)")}\n\n#{@backfilled}")
      when "tool"
        mcp("history", command: RbConfig.ruby, args: [File.join(__dir__, "history_server.rb"), path("history")]) +
          system_prompt(format(NOTE, "through the search_history and read_history tools"))
      when "holdout" then folder(holdout_name(question), "as text files in")
      when "raw" then folder("raw", "as Claude Code transcripts (JSONL) in")
      else folder(arm, "as text files in")
      end
    end

    def holdout_name(question) = "holdout-#{question["session"]}"

    def folder(name, kind)
      ["--add-dir", path(name)] + system_prompt(format(NOTE, "#{kind} #{path(name)}"))
    end

    def system_prompt(text) = text.to_s.empty? ? [] : ["--append-system-prompt", text]

    def mcp(name, **server)
      ["--mcp-config", JSON.generate(mcpServers: {name => server}), "--allowedTools", "mcp__#{name}"]
    end

    def claude_memory(project, config)
      env = {CLAUDE_PROJECT_DIR: path(project), CLAUDE_CONFIG_DIR: path(config)}
      env[:CLAUDE_MEMORY_EMBEDDING_PROVIDER] = "fastembed" if project == "backfilled"
      mcp("memory", command: RbConfig.ruby, args: ["-I", File.join(ROOT, "lib"), File.join(ROOT, "exe/claude-memory"), "serve-mcp"], env: env)
    end

    # The product as a user has it: its own hook, import, and tools, and nothing
    # in the prompt about memory.
    def installed
      hook = "CLAUDE_CONFIG_DIR=#{path("installed-config")} BUNDLE_GEMFILE=#{ROOT}/Gemfile " \
        "#{RbConfig.ruby} -I#{ROOT}/lib #{ROOT}/exe/claude-memory hook context"
      settings = {autoMemoryEnabled: true, autoMemoryDirectory: path("notes"),
                  hooks: {SessionStart: [{hooks: [{type: "command", command: hook}]}]}}
      env = {CLAUDE_PROJECT_DIR: path("installed"), CLAUDE_CONFIG_DIR: path("installed-config")}
      ["--setting-sources", "project", "--settings", JSON.generate(settings), "--add-dir", path("notes")] +
        mcp("memory", command: RbConfig.ruby, args: ["-I", "#{ROOT}/lib", "#{ROOT}/exe/claude-memory", "serve-mcp"], env: env)
    end

    # Imports the frozen sessions the way a first run would: transcripts for those
    # Claude Code still has, the database for the rest.
    def prepare_product
      clone("installed") { |dir| FileUtils.rm_f(Dir[File.join(dir, GENERATED)]) }
      FileUtils.mkdir_p([path("installed/.claude"), path("installed-config"), path("transcripts")])
      copy_database(File.join(@project_path, ".claude/memory.sqlite3"), path("installed/.claude/memory.sqlite3"))
      copy_database(File.join(@config_dir, "memory.sqlite3"), path("installed-config/memory.sqlite3"))

      store = ClaudeMemory::Store::SQLiteStore.new(path("installed/.claude/memory.sqlite3"))
      known = @sessions.map(&:id)
      unknown = store.content_items.exclude(session_id: nil).exclude(session_id: known)
      store.content_items.where(id: unknown.select(:id)).update(source: "left_out_of_evaluation")
      @sessions.reject { |s| s.deleted }.each { |s| File.write(path("transcripts/#{s.id}.jsonl"), s.raw) }
      archive = ClaudeMemory::History::Archive.for_database(store.db_path)
      ClaudeMemory::History::Recorder.new(archive).backfill(transcript_dirs: [path("transcripts")], store: store)
      store.close
    end

    def copy_database(from, to)
      return unless File.exist?(from)

      system("sqlite3", from, ".backup '#{to}'", exception: true)
      store = ClaudeMemory::Store::SQLiteStore.new(to)
      ClaudeMemory::Sweep::Sweeper.new(store).run!
      store.close
    end

    def prepare_memory
      copy_databases
      @injected = injected_context("project", "config")
    end

    def prepare_facts
      @backfill.build(@sessions.sort_by(&:date), project_dir: path("backfilled"), config_dir: path("backfilled-config"))
      @backfilled = injected_context("backfilled", "backfilled-config")
    end

    def copy_transcripts
      FileUtils.mkdir_p(path("raw"))
      @sessions.each { |s| File.write(File.join(path("raw"), "#{s.id}.jsonl"), s.raw) }
    end

    def path(name) = File.join(@root, name)

    def native
      settings = {autoMemoryEnabled: true, autoMemoryDirectory: path("notes")}
      ["--setting-sources", "project", "--settings", JSON.generate(settings), "--add-dir", path("notes")]
    end

    def clone(name)
      env = {"GIT_LFS_SKIP_SMUDGE" => "1"}
      ok = system(env, "git", "clone", "-q", "--no-hardlinks", "--depth", "1", "file://#{@project_path}", path(name))
      raise "could not clone project" unless ok

      yield path(name)
    end

    def copy_notes
      FileUtils.mkdir_p(path("notes"))
      slug = @project_path.gsub(/[^A-Za-z0-9]/, "-")
      FileUtils.cp(Dir[File.join(@config_dir, "projects", slug, "memory", "*.md")], path("notes"))
    end

    # The databases are copied with the current release's cleanup applied.
    def copy_databases
      FileUtils.mkdir_p([path("project/.claude"), path("config")])
      {File.join(@project_path, ".claude/memory.sqlite3") => path("project/.claude/memory.sqlite3"),
       File.join(@config_dir, "memory.sqlite3") => path("config/memory.sqlite3")}.each do |from, to|
        next unless File.exist?(from)

        system("sqlite3", from, ".backup '#{to}'", exception: true)
        store = ClaudeMemory::Store::SQLiteStore.new(to)
        ClaudeMemory::Sweep::Sweeper.new(store).run!
        store.close
      end
    end

    def write_history(name, sessions)
      FileUtils.mkdir_p(path(name))
      sessions.each { |s| File.write(File.join(path(name), "#{s.date[0, 10]}-#{s.id[0, 8]}.txt"), s.conversation) }
    end

    def injected_context(project, config)
      manager = ClaudeMemory::Store::StoreManager.new(
        global_db_path: path("#{config}/memory.sqlite3"),
        project_db_path: path("#{project}/.claude/memory.sqlite3"), project_path: path(project)
      )
      manager.ensure_both!
      ClaudeMemory::Hook::ContextInjector.new(manager, source: "startup").generate_context.to_s
    ensure
      manager&.close
    end
  end
end
