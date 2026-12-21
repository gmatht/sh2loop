# Rollback playbook — shared JS backend source

Use this when a change to `sh2perl/js-backends/` breaks one or more backends.

## Detect

1. Run `./fail-js-backends`. Note which backend(s) fail and the probe/cross-check numbers.
2. Run `./harness/check-js-backends-symlink.sh` to rule out symlink drift.
3. Run `./harness/js-backends-hash.sh` and compare to any `.js-backends-hash` pins.

## Revert the shared source

1. In `sh2perl/`, revert the offending commit:
   `git -C sh2perl revert <commit>` (or `git reset --hard <good-commit>` if local only).
2. If the commit is already pushed, use `git revert` and push; do not force-push shared branches without approval.
3. Bump the `sh2perl` gitlink in the workspace: `git add sh2perl && git commit`.

## Resync backends

1. Run `./setup_backends.sh --sync` to merge main into each backend branch.
2. Run `./fail-js-backends` again. All 14 backends should pass.

## If one backend still fails

- Check that backend's `BACKEND.md` for an overlay that may now conflict.
- Remove or update the overlay; overlays are reviewed manually.
- Re-run `./fail-js-backends <backend>`.

## If the symlink itself is broken

1. Run `./setup_backends.sh --check` to see which backends are affected.
2. Run `./setup_backends.sh` (no args) to recreate missing symlinks.
3. Never delete a real `js-backends` directory by hand; move it first.

## Escalate

- If more than 3 backends fail after revert, stop and investigate before further changes.
- Record the incident in `sh2perl/js-backends/CHANGELOG.md`.
