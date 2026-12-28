# Detect Changes

Tells whether a pull request needs the heavy CI jobs (`bin/detect_code_changes`). The `code` output is `false` when either:

- every file the pull request changes is docs, or
- every file changed since the last green run of the calling workflow on the same branch is docs, in the pull request and in the base branch. A re-run never skips this way.

It is `true` in every other case: other events, an empty diff, and any error.

Docs are `*.md`, `LICENSE*`, `MIT-LICENSE`, `.github/ISSUE_TEMPLATE/*`, `.github/FUNDING.yml` and images (`*.png`, `*.jpg`, `*.jpeg`, `*.svg`, `*.gif`). Anything under `lib/`, `spec/`, `test/`, `ext/` or `bin/` is code, and so is everything else. A renamed file counts under both its names.

The second rule works only inside a reusable workflow of the same repo (`uses: ./.github/workflows/...`): only there the runs API names the merge commit that a green run tested, in `referenced_workflows`. Called from a plain job, only the first rule can skip, which is safe.

Put the action in that reusable workflow. It checks out the pull request's merge commit (the default ref) with `fetch-depth: 2`; with any other checkout `code` is `true`. With `persist-credentials: false` the action fetches the green merge commit anonymously, so in a private repo the second rule never skips.

```yaml
# .github/workflows/ci_changes.yml
on:
  workflow_call:
    outputs:
      code:
        value: ${{ jobs.detect.outputs.code }}

jobs:
  detect:
    runs-on: ubuntu-latest
    outputs:
      code: ${{ steps.detect.outputs.code }}
    steps:
      - uses: actions/checkout@<commit SHA> # vX
        with:
          fetch-depth: 2
          persist-credentials: false
      - name: Detect code changes
        id: detect
        uses: karafka/misc/.github/actions/detect-changes@<commit SHA> # master
```

The CI workflow calls the reusable workflow and gates the heavy jobs on its output. The calling job grants `contents: read` and `actions: read`, which the action needs to check out and to find the last green run:

```yaml
jobs:
  changes:
    permissions:
      contents: read
      actions: read
    uses: ./.github/workflows/ci_changes.yml

  tests:
    needs: changes
    if: needs.changes.outputs.code == 'true'
```
