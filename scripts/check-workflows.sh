#!/usr/bin/env bash
# Parses the workflow files, checks the yearly deploy schedule, and checks that no workflow writes
# statuses or runs on pull_request_target (AGENTS.md rule 5). deploy-pages.yml's guard, permissions
# (workflow, package and deploy) and package's checkout are pinned. Docker only, no network: the
# Ruby runs in the jekyll-build-pages image that the build step pulls, so it uses the same YAML
# library CI does. The image is amd64-only. --user keeps the container from writing as root; the
# workflows mount is read-only.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)

command -v docker >/dev/null 2>&1 || { echo "error: docker not found; install Docker" >&2; exit 1; }
docker info >/dev/null 2>&1 || { echo "error: cannot connect to the Docker daemon; is Docker running?" >&2; exit 1; }

version=$(sed -nE 's|.*actions/jekyll-build-pages@[0-9a-f]{40} # (v[0-9]+\.[0-9]+\.[0-9]+).*|\1|p' "$root/.github/workflows/check-site.yml" | head -n1)
if [[ -z "$version" ]]; then
  echo "error: could not read jekyll-build-pages version from .github/workflows/check-site.yml" >&2
  exit 1
fi

# Ruby program run in the container. Psych reads the bare key on: as true, so both
# spellings are accepted. on: may be an event name, a list or a mapping, as GitHub
# allows; deploy-pages.yml needs a mapping for its schedule and push keys. YAML
# anchors and aliases are allowed, as in GitHub Actions.
read -r -d '' check_rb <<'RUBY' || true
require "yaml"

# Reports "FILE: reason" per problem; GITHUB_ACTIONS switches to annotations.
ci = !ENV["GITHUB_ACTIONS"].to_s.empty?
problems = 0
report = lambda do |name, reason|
  problems += 1
  if ci
    puts "::error file=.github/workflows/#{name}::#{reason}"
  else
    warn "error: #{name}: #{reason}"
  end
end

files = (Dir.glob("/w/*.yml") + Dir.glob("/w/*.yaml")).sort
abort "error: no workflow files found" if files.empty?
report.call("deploy-pages.yml", "is missing; the Pages deploy's guard, permissions and checkout are not pinned") unless files.any? { |f| File.basename(f) == "deploy-pages.yml" }

files.each do |path|
  name = File.basename(path)
  begin
    w = YAML.load_file(path, aliases: true)
  rescue Psych::Exception => e
    report.call(name, "does not parse (#{e.class})")
    next
  end
  on = w.is_a?(Hash) ? (w.key?(true) ? w[true] : w["on"]) : nil
  unless [Hash, Array, String].any? { |t| on.is_a?(t) } && w["jobs"].is_a?(Hash)
    report.call(name, "no on: trigger or no jobs: mapping")
    next
  end

  # No workflow may write statuses or run on pull_request_target (AGENTS.md rule 5), at the
  # workflow or the job level.
  jobs = w["jobs"]
  scopes = [w["permissions"]] + jobs.values.map { |j| j.is_a?(Hash) ? j["permissions"] : nil }
  if scopes.any? { |p| p == "write-all" || (p.is_a?(Hash) && p["statuses"] == "write") }
    report.call(name, "requests statuses: write or write-all; no workflow may")
  end
  triggers = on.is_a?(Hash) ? on.keys : Array(on)
  report.call(name, "runs on pull_request_target; no workflow may") if triggers.include?("pull_request_target")

  next unless name == "deploy-pages.yml"
  # Pages deploy (issue #151): both jobs run only in the upstream repository; no write at the workflow
  # level; package reads only; deploy alone writes Pages and fetches the OIDC token; package's checkout
  # does not leave the job token in .git/config.
  deploy_if = "github.repository == 'lioramilbaum/lioramilbaum.github.io'"
  report.call(name, "top-level permissions are not exactly contents: read; pages: write and id-token: write belong on the deploy job only (issue #151)") unless w["permissions"] == { "contents" => "read" }
  report.call(name, "jobs are not exactly package and deploy") unless jobs.keys.map(&:to_s).sort == ["deploy", "package"]
  package = jobs["package"].is_a?(Hash) ? jobs["package"] : nil
  deploy = jobs["deploy"].is_a?(Hash) ? jobs["deploy"] : nil
  report.call(name, "has no package job mapping; its permissions and checkout cannot be checked") unless package
  report.call(name, "has no deploy job mapping; its permissions cannot be checked") unless deploy
  if package
    report.call(name, "job package if is not exactly #{deploy_if}; the deploy runs in the upstream repository only, so a fork never publishes a copy (issue #151)") unless package["if"].to_s.gsub(/\s+/, " ").strip == deploy_if
    report.call(name, "job package permissions are not exactly contents: read and pages: read; it must not write (issue #151)") unless package["permissions"] == { "contents" => "read", "pages" => "read" }
    steps = package["steps"].is_a?(Array) ? package["steps"] : []
    checkouts = steps.select { |s| s.is_a?(Hash) && s["uses"].to_s.start_with?("actions/checkout@") }
    report.call(name, "job package does not have exactly one actions/checkout step") unless checkouts.size == 1
    with = checkouts.size == 1 && checkouts[0]["with"].is_a?(Hash) ? checkouts[0]["with"] : {}
    report.call(name, "job package checkout does not set persist-credentials: false; the job token stays in .git/config for the later steps (issue #151)") unless with["persist-credentials"] == false
  end
  report.call(name, "job deploy if is not exactly #{deploy_if}; the deploy runs in the upstream repository only, so a fork never publishes a copy (issue #151)") if deploy && deploy["if"].to_s.gsub(/\s+/, " ").strip != deploy_if
  report.call(name, "job deploy permissions are not exactly pages: write and id-token: write (issue #151)") if deploy && deploy["permissions"] != { "pages" => "write", "id-token" => "write" }
  unless on.is_a?(Hash)
    report.call(name, "on: is not a mapping")
    next
  end

  schedule = Array(on["schedule"]).map { |s| s.is_a?(Hash) ? s["cron"] : nil }
  report.call(name, "schedule is not exactly cron '17 0 1 1 *'") unless schedule == ["17 0 1 1 *"]
  push = on["push"]
  report.call(name, "push trigger is not main") unless push.is_a?(Hash) && push["branches"] == ["main"]
  report.call(name, "no workflow_dispatch fallback") unless on.key?("workflow_dispatch")
end

exit 1 if problems.positive?
RUBY

docker run --rm --platform linux/amd64 --network none --user "$(id -u):$(id -g)" \
  --entrypoint ruby \
  -e GITHUB_ACTIONS="${GITHUB_ACTIONS:-}" \
  -v "$root/.github/workflows:/w:ro" \
  "ghcr.io/actions/jekyll-build-pages:$version" \
  -ryaml -e "$check_rb"

echo "Workflow checks passed"
