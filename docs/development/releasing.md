# Releasing

Releases are built by GitHub Actions when a version tag is pushed. A release contains the app (`AndroidProduction.zip` with the APK) and the Home Assistant integration (`Integration.zip`), and uploads the APK to the Meta Store.

## Version Tags

| Tag | GitHub | Meta Store channel |
|---|---|---|
| `v0.7.0-alpha.1` | Pre-release | `alpha` |
| `v0.7.0-beta.1` | Pre-release | `beta` |
| `v0.7.0-rc.1` | Pre-release | `rc` |
| `v0.7.0` | Release, marked as Latest | `store` (production), after approval |
| `v0.7.0-test` | Pre-release with a debug build | none |

Other tags make the release fail. Minor and patch versions go up to 99, and the alpha, beta and rc numbers from 1 to 29.

Pre-releases are only offered in the Marketplace to users who turned on beta versions.

## Creating a Release

Create the tag in either way:

- Run the **Create new Release** workflow (`release.yml`) from the Actions tab, with the tag name and a description. It tags the latest commit on `main` and pushes the tag.
- Or tag and push it yourself:

  ```bash
  git tag -m "Description" v0.7.0 main
  git push origin v0.7.0
  ```

The tag starts **Build Release APK** (`build-prod.yml`):

1. **Read Version** checks the tag and works out the Android version code and the Meta Store channel.
2. **Package Home Assistant Integration** sets `version` in `manifest.json` to the tag and zips `custom_components/immersive_home` into `Integration.zip`.
3. **Export Game** exports the `AndroidProduction` preset with Godot 4.7.2, signed with the release keystore. It creates the GitHub release with generated release notes and attaches the APK archive and `Integration.zip`. If you created the release on GitHub before, its text is kept and the files are added.
4. **Upload to Meta Store** uploads the APK to the tag's channel with Meta's Oculus Platform Utility. Uploads to the production channel wait for approval in the `meta-live` environment.

Tags ending in `-test` start **Build APK** (`build-debug.yml`) instead. It exports the `Android` preset as a debug build and creates a pre-release, without the integration and without a Meta Store upload.

## Version Numbers

You don't have to bump a version before a release, the tag is the version:

- The workflow writes the tag into `version/name` of the export preset and the calculated code into `version/code`. The app shows both at the bottom of the settings panel.
- The version code always increases: `major × 1000000 + minor × 10000 + patch × 100`, plus the alpha number, 30 + the beta number, 60 + the rc number, or 99 for a final release. For example `0.7.0-beta.1` is 70031 and `0.7.0` is 70099.
- The integration's `manifest.json` gets the tag without the `v`, so the Marketplace and Home Assistant show the same version.

These changes are only made in the build, they aren't committed. The versions in `app/export_presets.cfg` and `manifest.json` in the repository stay as they are.

## Repository Settings

The workflows need these secrets and variables:

| Name | |
|---|---|
| `secrets.KEYSTORE_RELEASE` | The release keystore, base64 encoded. |
| `secrets.RELEASE_USER`, `secrets.RELEASE_PASSWORD` | The keystore's alias and password. |
| `secrets.META_APP_ID`, `secrets.META_APP_SECRET` | The app's ID and secret from the Meta Horizon developer dashboard. Without them the Meta Store upload is skipped. |
| `vars.META_AGE_GROUP` | `TEENS_AND_ADULTS`, `MIXED_AGES` or `CHILDREN`. |

Production uploads to the Meta Store need required reviewers on the `meta-live` environment (**Settings → Environments**).
