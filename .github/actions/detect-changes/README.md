# Detect Changes

Tells whether a pull request needs the heavy CI jobs (`bin/detect_code_changes`). The `code` output is `false` when either:

- every file the pull request changes is docs, or
- every file changed since the last green run of the calling workflow on the same branch is docs. A re-run never skips this way.

It is `true` in every other case: other events, an empty diff, 100 or more files since the green run, and any error.

Docs are `*.md`, `LICENSE*`, `MIT-LICENSE`, `.github/ISSUE_TEMPLATE/*`, `.github/FUNDING.yml` and images (`*.png`, `*.jpg`, `*.jpeg`, `*.svg`, `*.gif`). Anything under `lib/`, `spec/`, `test/`, `ext/` or `bin/` is code, and so is everything else. A renamed file counts under both its names.

The caller checks out the pull request's merge commit (the default ref) with `fetch-depth: 2`; with any other checkout `code` is `true`. The job needs `contents: read`, and `actions: read` to find the last green run:

```yaml
jobs:
  changes:
    runs-on: ubuntu-latest
    permissions:
      contents: read
      actions: read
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

  tests:
    needs: changes
    if: needs.changes.outputs.code == 'true'
```

The action also works inside a reusable workflow, where it looks up the green runs of the workflow that calls it. The job that calls the reusable workflow must then grant both permissions.
