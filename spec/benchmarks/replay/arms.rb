# frozen_string_literal: true

require "fileutils"
require "json"

module Replay
  # Prepares, for one project, the isolated workspaces each condition runs in.
  # Everything is copied: the real repository, notes, and databases are only read.
  class Arms
    NAMES = %w[none native memory history].freeze
    MEMORY_FILES = ["CLAUDE.md", "CLAUDE.local.md", "AGENTS.md", ".claude", ".mcp.json"].freeze
    GENERATED = ".claude/rules/claude_memory.*"

    HISTORY_NOTE = "Transcripts of past conversations about this project are text files in %s. " \
      "Search them with Grep when a question may depend on something discussed before."

    # @param root [String] empty directory outside any repository
    def initialize(project_path, root:, sessions:)
      @project_path = project_path
      @root = root
      @sessions = sessions
      @config_dir = File.expand_path("~/.claude")
    end

    def prepare
      clone("bare") { |dir| MEMORY_FILES.each { |name| FileUtils.rm_rf(File.join(dir, name)) } }
      clone("full") { |dir| FileUtils.rm_f(Dir[File.join(dir, GENERATED)]) }
      copy_notes
      copy_databases
      write_history
      @injected = injected_context
      self
    end

    def dir(arm) = path((arm == "none") ? "bare" : "full")

    # @return [Array<String>] CLI flags for the condition
    def args(arm)
      tools = ["--tools", Claude::READ_ONLY_TOOLS]
      case arm
      when "none" then tools + ["--safe-mode"]
      when "native" then tools + native
      when "memory"
        tools + native + ["--mcp-config", mcp_config, "--allowedTools", "mcp__memory"] +
          (@injected.empty? ? [] : ["--append-system-prompt", @injected])
      when "history"
        tools + native + ["--add-dir", path("history"), "--append-system-prompt", format(HISTORY_NOTE, path("history"))]
      end
    end

    private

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

    def write_history
      FileUtils.mkdir_p(path("history"))
      @sessions.each { |s| File.write(File.join(path("history"), "#{s.date[0, 10]}-#{s.id[0, 8]}.txt"), s.conversation) }
    end

    def injected_context
      manager = ClaudeMemory::Store::StoreManager.new(
        global_db_path: path("config/memory.sqlite3"),
        project_db_path: path("project/.claude/memory.sqlite3"), project_path: path("project")
      )
      manager.ensure_both!
      ClaudeMemory::Hook::ContextInjector.new(manager, source: "startup").generate_context.to_s
    ensure
      manager&.close
    end

    def mcp_config
      env = {CLAUDE_PROJECT_DIR: path("project"), CLAUDE_CONFIG_DIR: path("config")}
      JSON.generate(mcpServers: {memory: {command: "claude-memory", args: ["serve-mcp"], env: env}})
    end
  end
end
