# Working on Snag

`Snag/` is the addon. Everything else in the repo is tooling, tests and docs.

## Install (dev)

Junction `Snag/` into a client's AddOns folder, so edits in the repo are live after `/reload`:

    cmd /c mklink /J "<WoW>\_retail_\Interface\AddOns\Snag" "<repo>\Snag"

The junction points at this checkout, so whichever branch is checked out is what the game loads.

## Tests

    lua tests/run.lua
    lua tests/run.lua test_core   # one file

The game runs Lua 5.1. `.github/workflows/tests.yml` runs the suite on Lua 5.4 and 5.1 for every push to `main` and every pull request, so both addon code and tests must stay valid Lua 5.1 (no `//`, `<<`, `&`, `goto` or `table.unpack`). `tests/bit_shim.lua` stands in for WoW's `bit` library on both versions.

`tests/fixtures/bug-groups.txt` must stay byte-identical with the site's copy in addon-bugs.

## Release

1. On a `release/<version>` branch, bump `## Version:` in all eight `Snag*.toc` files and in `package.json`, and add a `### Changes in <version>` section to `CHANGELOG.md`. Open a pull request and merge it to `main`.
2. Tag the merge commit with an annotated tag and push it:

       git tag -a v1.0.4 -m "Snag 1.0.4"
       git push origin v1.0.4

The tag starts `.github/workflows/release.yml`. It runs the tests, then the [BigWigs packager](https://github.com/BigWigsMods/packager) zips `Snag/` (rules in `.pkgmeta`), creates the GitHub release with `Snag-v1.0.4.zip` and `release.json`, and uploads the zip to CurseForge, Wago and WoWInterface with this version's section of `CHANGELOG.md` as its changelog. `tools/release-notes.sh` pulls that section out first, and stops the release if the tag doesn't match `## Version:` or `CHANGELOG.md` has no `### Changes in <version>` section. A tag containing `beta` or `alpha` goes out as that release type. Each upload needs its repository secret, or that site is skipped: `CF_API_TOKEN` (from curseforge.com/account/api-tokens), `WAGO_API_TOKEN` (from your Wago account) and `WOWI_API_TOKEN` (from your WoWInterface account). The project IDs are the TOCs' `X-Curse-Project-ID`, `X-Wago-ID` and `X-WoWI-ID`.

The release's last step, `tools/upload-to-site.sh`, sends the same zip to bugs.chrissiena.com as a draft for the Snag Companion app; make it live on the addon's page there. It needs `BUGS_UPLOAD_TOKEN`, an upload token for Snag made on the site. To send a version that's already released, run the "Upload a release to the site" workflow by hand with its tag; it packages that tag and skips every other upload.

The packager uploads files only: it never changes the project description on CurseForge, Wago or WoWInterface. When the README changes in a way players should see, paste it into each site's description by hand.

Every pull request runs the packager as a dry run (the `package` job in `tests.yml`): the log lists the zip's contents and the zip is kept as a build artifact.

`npm run build` still builds the zip in `build/` locally, for testing a build by hand.

A daily GitHub Action (`.github/workflows/update-interface.yml`) opens a pull request when Blizzard's live or PTR versions move past the `## Interface:` lines. `Snag_Camelot.toc` follows WoW Forever's live version from Blizzard's patch server. Test in-game before merging it into a release.
