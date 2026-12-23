# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "tmpdir"

RSpec.describe "Plugin wrapper scripts" do
  let(:project_root) { File.expand_path("../../..", __dir__) }
  let(:bash) { "/bin/bash" }
  let(:bin_dir) { Dir.mktmpdir }

  after { FileUtils.remove_entry(bin_dir) }

  # Puts a fake claude-memory on PATH and runs the script against it.
  def run_with_binary(body, *args)
    path = File.join(bin_dir, "claude-memory")
    File.write(path, "#!/bin/sh\n#{body}\n")
    File.chmod(0o755, path)
    Open3.capture3({"PATH" => "#{bin_dir}:/usr/bin:/bin"}, bash, script, *args, stdin_data: "{}")
  end

  describe "scripts/serve-mcp.sh" do
    let(:script) { File.join(project_root, "scripts", "serve-mcp.sh") }

    context "when claude-memory is not in PATH" do
      it "outputs JSON-RPC error and exits 1" do
        stdout, _stderr, status = Open3.capture3(
          {"PATH" => "/nonexistent"},
          bash, script
        )
        expect(status.exitstatus).to eq(1)
        expect(stdout).to include("jsonrpc")
        expect(stdout).to include("claude-memory gem not found")
      end
    end

    it "reports a JSON-RPC error when the binary is a shim that cannot run" do
      stdout, _stderr, status = run_with_binary("exit 1")
      expect(status.exitstatus).to eq(1)
      expect(JSON.parse(stdout).dig("error", "message")).to include("gem install claude_memory")
    end

    it "starts the server when the binary runs" do
      stdout, _stderr, status = run_with_binary('echo "$@"')
      expect(status.exitstatus).to eq(0)
      expect(stdout).to eq("serve-mcp\n")
    end
  end

  describe "scripts/hook-runner.sh" do
    let(:script) { File.join(project_root, "scripts", "hook-runner.sh") }

    context "when claude-memory is not in PATH" do
      it "outputs install message to stderr and exits 0" do
        _stdout, stderr, status = Open3.capture3(
          {"PATH" => "/nonexistent"},
          bash, script, "ingest",
          stdin_data: "{}"
        )
        expect(status.exitstatus).to eq(0)
        expect(stderr).to include("gem install claude_memory")
      end
    end

    it "exits 0 when the binary is a shim that cannot run" do
      _stdout, stderr, status = run_with_binary("exit 1", "context")
      expect(status.exitstatus).to eq(0)
      expect(stderr).to include("does not run under the active Ruby")
    end

    it "passes arguments and stdin through" do
      stdout, _stderr, status = run_with_binary('echo "$@"; cat', "ingest", "--async")
      expect(status.exitstatus).to eq(0)
      expect(stdout).to eq("hook ingest --async\n{}")
    end

    it "does NOT hide a real hook failure from a working binary" do
      _stdout, _stderr, status = run_with_binary('[ "$1" = "--version" ] && exit 0; exit 2', "context")
      expect(status.exitstatus).to eq(2)
    end
  end
end
