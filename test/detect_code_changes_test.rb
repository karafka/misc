# frozen_string_literal: true

require "fileutils"
require "json"
require "minitest/autorun"
require "minitest/spec"
require "open3"
require "tmpdir"

describe "bin/detect_code_changes" do
  before do
    @dir = Dir.mktmpdir
    @repo = File.join(@dir, "repo")
    @api = File.join(@dir, "api")
    @fake_bin = File.join(@dir, "bin")
    FileUtils.mkdir_p([@repo, @api, @fake_bin])

    install_fake_curl
    git("init", "-q", "-b", "master")
    commit("lib/foo.rb" => "puts 1\nputs 2\nputs 3\n", "README.md" => "readme\n")
  end

  after { FileUtils.remove_entry(@dir) }

  describe "whole pull request" do
    it "expect any other event to count as code" do
      pull_request("README.md" => "new\n")

      %w[push schedule workflow_dispatch pull_request_target].each do |event|
        assert_code "true", /event is not pull_request/, env: {"EVENT_NAME" => event}
      end
    end

    it "expect a docs-only pull request to skip without calling the API" do
      pull_request(
        "README.md" => "new\n",
        "docs/guide.md" => "guide\n",
        "LICENSE-COMM" => "license\n",
        "MIT-LICENSE" => "license\n",
        ".github/ISSUE_TEMPLATE/bug.yml" => "bug\n",
        ".github/FUNDING.yml" => "funding\n",
        "a.png" => "x", "b.jpg" => "x", "c.jpeg" => "x", "d.svg" => "x", "e.gif" => "x"
      )

      output = assert_code("false", /only docs in the pull request/)

      assert_includes output, "- docs/guide.md\n"
      assert_empty requests
    end

    it "expect a code pull request to count as code" do
      pull_request("lib/foo.rb" => "puts 4\n")

      assert_code "true", /no green run/
    end

    it "expect a mixed pull request to count as code" do
      pull_request("README.md" => "new\n", "lib/foo.rb" => "puts 4\n", "zzz.md" => "last\n")

      assert_code "true", /no green run/
    end

    it "expect a file on neither list to count as code" do
      pull_request("Gemfile" => "source\n")

      assert_code "true", /no green run/
    end

    it "expect docs under code directories to count as code" do
      %w[lib spec test ext bin].each do |directory|
        pull_request("#{directory}/notes.md" => "notes\n")

        assert_code "true", /no green run/
      end
    end

    it "expect an empty diff to count as code" do
      pull_request({})

      assert_code "true", /empty diff/
      assert_empty requests
    end

    it "expect a code file renamed to .md to count as code" do
      pull_request("lib/foo.rb" => nil, "foo.md" => "puts 1\nputs 2\nputs 3\n")

      output = assert_code("true", /no green run/)

      assert_includes output, "- lib/foo.rb\n"
    end
  end

  describe "follow-up commits" do
    before { pull_request("lib/foo.rb" => "puts 4\n") }

    it "expect only docs since the green run to skip" do
      stub_runs(green_run)
      stub_compare(files: [{filename: "README.md"}, {filename: "docs/a.md", previous_filename: "docs/b.md"}])

      output = assert_code("false", /only docs since green green1/)

      assert_includes output, "- docs/b.md\n"
      assert_equal [
        "https://api.github.com/repos/karafka/demo/actions/workflows/ci.yml/runs" \
        "?event=pull_request&status=success&branch=feature&per_page=30",
        "https://api.github.com/repos/karafka/demo/compare/green1...#{@head}?per_page=100"
      ], requests
    end

    it "expect code since the green run to count as code" do
      stub_runs(green_run)
      stub_compare(files: [{filename: "README.md"}, {filename: "lib/foo.rb"}])

      assert_code "true", /code changed since green green1: lib\/foo\.rb/
    end

    it "expect docs under lib/ to count as code" do
      stub_runs(green_run)
      stub_compare(files: [{filename: "lib/notes.md"}])

      assert_code "true", /code changed since green green1: lib\/notes\.md/
    end

    it "expect a code file renamed to .md to count as code" do
      stub_runs(green_run)
      stub_compare(files: [{filename: "foo.md", previous_filename: "lib/foo.rb", status: "renamed"}])

      assert_code "true", /code changed since green green1: lib\/foo\.rb/
    end

    it "expect the latest green run to be used" do
      stub_runs(
        green_run(head_sha: "older", created_at: "2026-01-01T00:00:00Z"),
        green_run(head_sha: "latest", created_at: "2026-01-03T00:00:00Z"),
        green_run(head_sha: "middle", created_at: "2026-01-02T00:00:00Z")
      )
      stub_compare(files: [{filename: "README.md"}])

      assert_code "false", /only docs since green latest/
    end

    it "expect no green run to count as code" do
      stub_runs

      assert_code "true", /no green run/
    end

    it "expect runs that do not qualify to be ignored" do
      [
        {head_repository: {full_name: "fork/demo"}},
        {head_repository: nil},
        {head_sha: @head},
        {conclusion: "failure"}
      ].each do |attributes|
        stub_runs(green_run(**attributes))

        assert_code "true", /no green run/
      end
    end

    it "expect a re-run to count as code without calling the API" do
      stub_runs(green_run)
      stub_compare(files: [{filename: "README.md"}])

      assert_code "true", /re-run \(attempt 2\)/, env: {"RUN_ATTEMPT" => "2"}
      assert_empty requests
    end

    it "expect a green head that is not an ancestor to count as code" do
      stub_runs(green_run)

      %w[diverged behind identical].each do |status|
        stub_compare(status: status, files: [{filename: "README.md"}])

        assert_code "true", /green head green1 is not an ancestor \(#{status}\)/
      end
    end

    it "expect an empty file list to count as code" do
      stub_runs(green_run)
      stub_compare(files: [])

      assert_code "true", /no files changed since green green1/
    end

    it "expect 100 files to count as code" do
      stub_runs(green_run)
      stub_compare(files: Array.new(100) { |index| {filename: "#{index}.md"} })

      assert_code "true", /100\+ files changed/
    end

    it "expect the limit to count files, not names" do
      stub_runs(green_run)
      stub_compare(files: Array.new(99) { |index| {filename: "#{index}.md", previous_filename: "old#{index}.md"} })

      assert_code "false", /only docs since green green1/
    end

    it "expect the branch name to be URL-encoded" do
      stub_runs(green_run)
      stub_compare(files: [{filename: "README.md"}])

      assert_code "false", /only docs/, env: {"HEAD_REF" => "fix/a&b=c #1+$(id)%ż"}
      assert_includes requests.first, "&branch=fix%2Fa%26b%3Dc%20%231%2B%24%28id%29%25%C5%BC&per_page=30"
    end

    it "expect the workflow file to be found when its ref contains @ and /" do
      stub_runs(green_run)
      stub_compare(files: [{filename: "README.md"}])

      assert_code "false", /only docs/,
        env: {"WORKFLOW_REF" => "karafka/demo/.github/workflows/linux.yml@refs/heads/a@b/c"}
      assert_includes requests.first, "/actions/workflows/linux.yml/runs?"
    end
  end

  describe "errors" do
    before { pull_request("lib/foo.rb" => "puts 4\n") }

    it "expect a runs API failure to count as code" do
      FileUtils.rm_f(File.join(@api, "runs"))

      assert_code "true", /runs API failed/
    end

    it "expect a compare API failure to count as code" do
      stub_runs(green_run)

      assert_code "true", /compare API failed/
    end

    it "expect invalid runs JSON to count as code" do
      ["<html>", "[]", "{}"].each do |body|
        respond("runs", body)

        assert_code "true", /bad runs JSON/
      end
    end

    it "expect invalid compare JSON to count as code" do
      stub_runs(green_run)
      respond("compare", "<html>")

      assert_code "true", /bad compare JSON/
    end

    it "expect empty API responses to count as code" do
      respond("runs", "")
      assert_code "true", /no green run/

      stub_runs(green_run)
      respond("compare", "")
      assert_code "true", /is not an ancestor/
    end

    it "expect a compare response without files to count as code" do
      stub_runs(green_run)
      respond("compare", JSON.generate(status: "ahead"))

      assert_code "true", /no files changed/
    end

    it "expect a missing variable to count as code" do
      %w[EVENT_NAME HEAD_SHA HEAD_REF HEAD_REPO REPO RUN_ATTEMPT WORKFLOW_REF GH_TOKEN].each do |name|
        [nil, ""].each { |value| assert_code "true", /is not/, env: {name => value} }
      end
    end

    it "expect a checkout without the parents to count as code" do
      shallow = File.join(@dir, "shallow")
      git("clone", "-q", "--depth", "1", "file://#{@repo}", shallow)

      assert_code "true", /not the merge commit/, chdir: shallow
    end

    it "expect a checkout of the pull request head to count as code" do
      git("checkout", "-q", "feature")
      commit("README.md" => "docs on top of code\n")

      assert_code "true", /not the merge commit/, env: {"HEAD_SHA" => git("rev-parse", "HEAD")}
    end

    # HEAD^1..HEAD holds only what came from master there, not the code of the pull request
    it "expect a checkout of a pull request head that merged master to count as code" do
      git("checkout", "-q", "master")
      commit("README.md" => "docs from master\n")
      git("checkout", "-q", "feature")
      git("merge", "-q", "--no-ff", "-m", "merge master", "master")

      assert_code "true", /not the merge commit/, env: {"HEAD_SHA" => git("rev-parse", "HEAD")}
    end

    it "expect a directory that is not a git repo to count as code" do
      assert_code "true", /not the merge commit/, chdir: @api
    end
  end

  # Runs the script and checks its only output, its logged reason and that it exits with 0
  def assert_code(expected, reason, env: {}, chdir: @repo)
    github_output = File.join(@dir, "github_output")
    File.write(github_output, "")

    output, status = Open3.capture2e(
      default_env.merge("GITHUB_OUTPUT" => github_output).merge(env),
      script,
      chdir: chdir
    )

    assert_equal "code=#{expected}\n", File.read(github_output), output
    assert_match reason, output.lines.last
    assert_equal 0, status.exitstatus

    output
  end

  def script
    File.expand_path("../bin/detect_code_changes", __dir__)
  end

  def default_env
    {
      "PATH" => "#{@fake_bin}:#{ENV.fetch("PATH")}",
      "FAKE_API" => @api,
      "GH_TOKEN" => "token",
      "EVENT_NAME" => "pull_request",
      "REPO" => "karafka/demo",
      "WORKFLOW_REF" => "karafka/demo/.github/workflows/ci.yml@refs/pull/1/merge",
      "HEAD_REF" => "feature",
      "HEAD_REPO" => "karafka/demo",
      "HEAD_SHA" => @head,
      "RUN_ATTEMPT" => "1"
    }
  end

  # Replaces curl: logs the URL and prints the stubbed body, or fails like `curl -f` without one
  def install_fake_curl
    path = File.join(@fake_bin, "curl")
    File.write(path, <<~'BASH')
      #!/usr/bin/env bash
      url="${*: -1}"
      echo "$url" >> "$FAKE_API/requests"
      case "$url" in
        */compare/*) body="$FAKE_API/compare" ;;
        */runs\?*) body="$FAKE_API/runs" ;;
        *) exit 22 ;;
      esac
      [ -f "$body" ] || exit 22
      cat "$body"
    BASH
    File.chmod(0o755, path)
  end

  def requests
    path = File.join(@api, "requests")

    File.exist?(path) ? File.readlines(path, chomp: true) : []
  end

  def respond(name, body)
    File.write(File.join(@api, name), body)
  end

  def stub_runs(*runs)
    respond("runs", JSON.generate(workflow_runs: runs))
  end

  def stub_compare(files:, status: "ahead")
    respond("compare", JSON.generate(status: status, files: files))
  end

  def green_run(**attributes)
    {
      head_sha: "green1",
      head_repository: {full_name: "karafka/demo"},
      conclusion: "success",
      created_at: "2026-01-01T00:00:00Z"
    }.merge(attributes)
  end

  # Commits the files on a branch and checks out its merge commit, like actions/checkout does
  def pull_request(files)
    git("checkout", "-q", "-B", "feature", "master")
    commit(files)
    @head = git("rev-parse", "HEAD")
    git("checkout", "-q", "--detach", "master")
    git("merge", "-q", "--no-ff", "-m", "merge", "feature")
    stub_runs
  end

  # A nil content removes the file
  def commit(files)
    files.each do |name, content|
      path = File.join(@repo, name)
      next File.delete(path) unless content

      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, content)
    end

    git("add", "-A")
    git("commit", "-q", "--allow-empty", "-m", "commit")
  end

  def git(*args)
    env = {
      "GIT_CONFIG_GLOBAL" => File::NULL,
      "GIT_CONFIG_NOSYSTEM" => "1",
      "GIT_AUTHOR_NAME" => "Test",
      "GIT_AUTHOR_EMAIL" => "test@example.com",
      "GIT_COMMITTER_NAME" => "Test",
      "GIT_COMMITTER_EMAIL" => "test@example.com"
    }
    output, status = Open3.capture2e(env, "git", *args, chdir: @repo)
    raise "git #{args.join(" ")} failed: #{output}" unless status.success?

    output.strip
  end
end
