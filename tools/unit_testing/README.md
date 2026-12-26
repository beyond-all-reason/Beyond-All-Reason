# Unit tests on the engine's Lua, using docker compose

CI runs the unit tests on recoil-lua, the engine's float32 Lua. This runs them the same way on your own machine. From
this directory:

```sh
docker compose run --rm unit-tests                                           # the whole suite
docker compose run --rm unit-tests spec/common/lib_spline_spec.lua           # one spec file
docker compose run --rm unit-tests -- -t focus                               # options for busted go after --
docker compose run --rm -e SPEC_ORDER=reverse unit-tests                     # in reverse file order, CI's second run
```

Give a spec file's path from the root of the repository, with forward slashes. The first run builds the image, which
takes a few minutes, and so does the first run after a change to `.github/workflows/test_unit.yml` or
`.github/recoil-lua/ENGINE`.

The tests run on a copy in memory, so they cannot change your checkout. The copy includes new files that git does not
track yet, but not ignored ones.

- It needs a normal clone. It does not work in a git worktree.
- Each run downloads the test dependencies, so it needs a network connection.
