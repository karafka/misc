# Karafka misc changelog

## 1.0.0 (2026-12-28)
- [Feature] Add `bin/verify_changelog`, which checks the tags of the Unreleased entries in the `CHANGELOG.md` of a Karafka ecosystem gem.
- [Feature] Add the `changelog-lint` composite action and the reusable `changelog-lint.yml` workflow, which run `bin/verify_changelog` from the `karafka/misc` commit the caller pins.
- [Feature] Add the `detect-changes` composite action, which runs `bin/detect_code_changes` to tell whether a pull request, or everything since its last green run, touches only docs.
- [Maintenance] Add CI that runs the `bin/verify_changelog` tests on Ruby 3.3, 3.4 and 4.0 and checks this `CHANGELOG.md` with the reusable `changelog-lint.yml` workflow, behind a `CI Success` job.
- [Fix] Keep json below 3 in `bin/sigstore`, so the `gem-push` and `sigstore-check` actions start again.
