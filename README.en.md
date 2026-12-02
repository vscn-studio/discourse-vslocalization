# Vintage Story mod localization

[简体中文](README.md) | **English**

Translate Vintage Story mods together at `/l10n` in Discourse. Edit and confirm translations one key at a time and track progress for each mod.

[Plugin repository](https://github.com/vscn-studio/discourse-vslocalization) · [Report an issue](https://github.com/vscn-studio/discourse-vslocalization/issues) · [Official Vintage Story ModDB](https://mods.vintagestory.at/)

## Contribute a translation

1. Open **Mod localization** in the sidebar. Search by mod name, ID or contributor, filter by progress, and sort by last update, name or progress. Project rows show the cover, author and progress. The mod name and **Official mod page** open its Vintage Story ModDB page. In **Contributors**, select an avatar to view votes, revisions, projects and AI usage. Select the contributor’s name to open their forum profile.
2. Select **Create localization**, enter the in-game mod ID (for example `carryon`), and choose a release from the mod catalog. You can enter an unlisted version manually. For the base game, enter `game`, confirm the game version and choose that installation’s `assets/game/lang/en.json`. Each mod ID and version has its own files, progress and revision history. Switch between existing versions at the top of the workspace.
3. Select a file when creating a project, or choose **Import language file** in the workspace later. In a full mod ZIP the importer reads matching language JSON under `assets/<domain>/lang/`. It also accepts ZIPs containing just `lang/`, language files at the ZIP root, and individual files such as `en.json` or `zh-cn.json`. Keys without an asset domain use the project's mod ID.
4. Select **Open workspace** on a project row. Search by key, source text or translation, then use **Save draft** or **Confirm translation** on the entry. You can also add keys in a specific asset domain. Omitting the domain uses the mod ID, so entering `drop-notice` in the Carry On project creates `carryon:drop-notice`.

**Save all drafts** saves your edits across pages and filters in the current project. **Confirm all** also confirms translated entries awaiting review throughout the project. Translations others updated after the workspace last loaded stay open for review. You can compare conflicting versions and continue editing your draft. Each change has its own revision.

Keys added manually by contributors await inclusion. The project creator, site admins and members of the configured management groups can open **Manage user-added keys**, filter by contributor and check or uncheck individual keys. Included keys appear in the workspace, project progress and bulk AI translation. Unchecking preserves the text, confirmation status and history for later inclusion. Managers' own additions, new keys from files and keys present before upgrading are included by default.

**Progress is the percentage of keys with a confirmed translation.** Translations found in the release start in **Needs review**. An empty project appears under **In progress**. Once every key is confirmed, the project moves to **Completed**. Saving an edited translation as a draft reopens it for review. **Project details** shows separate counts for total, translated and confirmed keys.

Open **Revision history** on a key to see who added, imported, edited, confirmed or restored it, when the change happened and what changed. Restoring an earlier version adds a revision. If two contributors edit the same key, the second person to save can compare the latest version and keep editing their own draft.

Source and target files can be uploaded separately. Imports add new keys, fill empty fields and record the uploader in the revision history. Re-uploading identical content skips existing keys. The size limits are 128 MiB per ZIP and 8 MiB per JSON file.

Guests can browse projects and history on public sites. Each catalog row shows the most recently updated version of a mod that matches the filters. Active members in good standing can create projects, import files, edit keys and confirm translations. Authorized groups can select **Delete project** to permanently remove the current version’s workspace, keys and revisions from the forum.

### Contributor votes and AI statistics

Members with editing access can upvote (+1) or downvote (−1) another contributor. Select the same arrow to withdraw or the other arrow to change your vote. Select the score to see voters. The grid defaults to net votes, with revision count breaking ties.

The AI share counts bulk AI drafts, single suggestions used as returned and suggestions edited before saving. Its denominator counts attributed submissions that wrote a changed, nonblank translation. Imports, restores, source-only changes and confirmations without a translation change are excluded. The detail view separately counts successful single-entry AI requests, requests to proofread existing text, confirmations and confirmations with text changes.

For example, one submission assisted by site AI out of four attributed translations displays **25% (1/4)**. Older bulk AI drafts count toward the total. Older submissions with unknown origin appear separately. External AI use cannot be identified. Contributors with no attributed submissions see “No attributed translation submissions yet.”

## Installation

Requires Discourse `2026.5.0` or later. The site imports uploaded language files directly. When `discourse-vsmod` is enabled, the plugin reads mod names, authors, covers and releases from its local catalog and project snapshots. Sidekiq fetches official ModDB metadata on a local miss.

### Docker

Once the deployment server can access the plugin repository, add the clone command to the existing `hooks.after_code` list in `containers/app.yml`.

```yaml
hooks:
  after_code:
    - exec:
        cd: $home/plugins
        cmd:
          - git clone https://github.com/vscn-studio/discourse-vslocalization.git
```

For a standard Docker installation, rebuild the container with these commands.

```sh
cd /var/discourse
./launcher rebuild app
```

### Development

Clone the plugin from the Discourse source root. If you already have the source locally, place the plugin directory at `plugins/discourse-vslocalization` and start with the migration command. Restart Rails, the frontend development server and Sidekiq after the migration.

```sh
git clone https://github.com/vscn-studio/discourse-vslocalization.git plugins/discourse-vslocalization
RAILS_ENV=development bundle exec rake db:migrate
```

## Site settings

Search the admin settings for `vslocalization` and enable `vslocalization_enabled` to open `/l10n`. Choose two different language codes from the game's language filenames. Each project stores the language pair in effect when it is created.

| Setting                                        | Default  | Purpose                                                        |
| ---------------------------------------------- | -------- | -------------------------------------------------------------- |
| `vslocalization_enabled`                       | `false`  | Enable the workspace, API and file imports                     |
| `vslocalization_project_manager_groups` | `admins` | Groups allowed to confirm legacy versions, manage user-added keys and delete version workspaces |
| `vslocalization_source_language`               | `en`     | Source language for new projects                               |
| `vslocalization_target_language`               | `zh-cn`  | Target language for new projects                               |
| `vslocalization_repository_sync_enabled` | `false` | Import from the translation package’s `main` branch and commit confirmed translations daily |
| `vslocalization_repository_push_hour_utc` | `0` | Daily publishing hour in UTC, from 0 to 23 (default 00:00 UTC) |
| `vslocalization_github_app_slug` | Empty | GitHub App slug for the personal fork wizard |
| `vslocalization_github_app_id` | Empty | Numeric GitHub App ID |
| `vslocalization_github_private_key` | Empty | Complete GitHub App PEM private key |
| `vslocalization_ai_enabled`                    | `true`   | Master switch for community and personal AI |
| `vslocalization_community_ai_suggestions_enabled` | `true` | Allow the community model for individual suggestions and proofreading |
| `vslocalization_community_ai_bulk_enabled` | `false` | Allow the community model for bulk translation |
| `vslocalization_ai_bulk_concurrency` | `4` | Maximum simultaneous requests per new bulk translation job, from 1 to 4 |
| `vslocalization_ai_prompt`                     | Empty    | Additional style and proofreading instructions                 |
| `vslocalization_ai_glossary`                   | Empty    | Preferred terminology, one pair per line, such as `ingot = 锭` |

Enable `vslocalization_ai_enabled` to allow AI translation. Players default to **Community AI**, which uses the default Discourse AI model (`ai_default_llm_model`). The gear beside **AI translate all** opens **AI settings**. Under **Personal AI**, choose OpenAI-compatible or Anthropic Messages and enter a public HTTPS API URL (for example, `https://api.openai.com/v1`), model ID and API key. **Test connection** sends a short test using the values in the form. **Save settings** applies the choice to the player's suggestions and bulk translations. Personal AI works even when the community has no default model.

Personal keys are encrypted on the server. Leave the key blank to reuse it, or enter it again when changing the URL or protocol. The selected model receives the language pair, mod ID, key, source text, current translation, site instructions and glossary. Personal mode also accepts additional instructions and terminology. **Suggest or proofread with AI** places the result in the editor for review.

**AI translate all** processes untranslated entries with source text. A request groups up to 24 short entries with a combined limit of 4 KiB for keys and source text. Each group shares the initiating player's current prompt and glossary. An entry that exceeds the size limit is sent on its own. Translations are matched by ID. Entries with missing, duplicate or invalid results are retried individually once.

Sidekiq can translate up to four groups at a time by default, depending on how many worker threads are available. The site limit applies to both community and personal AI. If the provider frequently rate-limits requests, lower the limit before retrying untranslated entries.

Each group is saved as it returns and the progress bar updates by entry count. Each draft has its own revision under the initiating player's name. Entries edited while the request was in progress are skipped. If the background queue stalls, reopening the workspace as the initiating player automatically resumes the batch. A key, quota, network or provider error stops the batch with a reason. After resolving it, select **Retry untranslated entries** to continue.

By default the community model is available for individual suggestions and proofreading. Personal AI supports both individual and bulk translation. The player who started the batch or a site admin can select **Stop bulk translation**. Saved drafts and revisions are kept, and a reply that arrives after the stop is discarded. Select **Continue with untranslated entries** to process the remaining keys.

For English-to-Simplified-Chinese projects, enter the contents of each file in the corresponding site setting.

| Site setting | File |
| --- | --- |
| `vslocalization_ai_prompt` | [Translation and proofreading instructions](localization-AI-prompt.txt) |
| `vslocalization_ai_glossary` | [English-to-Simplified-Chinese game glossary](localization-AI-glossary.txt) |

Each translation request sends both settings in full. For models with a smaller context window, select the glossary sections relevant to your mods. The glossary draws on the VSCN terminology project and bilingual game and mod files. [VSCN terminology](https://vscn-studio.github.io/VintageStory-Chinese-Language-Package/docs/terminology/)

## Sync with the translation package

With repository sync enabled, contributors edit and confirm translations using their forum accounts. Sidekiq reads from and writes to the package’s `main` branch. Contributors do not need a GitHub login, personal fork or pull request. [Translation package repository](https://github.com/vscn-studio/VintageStory-Chinese-Language-Package)

**Site setup**

1. Update the plugin, run the database migrations and make sure Sidekiq is running.
2. Give the GitHub App **Read and write** access to **Contents** and install it on `vscn-studio/VintageStory-Chinese-Language-Package`. If rules on `main` require a PR or restrict pushes, allow this App to commit directly under those rules. The plugin uses installation tokens and can run with webhooks disabled.
3. Set `vslocalization_github_app_id` to the numeric App ID and `vslocalization_github_private_key` to the full PEM private key. Enable `vslocalization_enabled` and `vslocalization_repository_sync_enabled`. Set `vslocalization_repository_push_hour_utc` to change the publishing hour.
4. An admin opens **Repository sync**, checks the directory for the current version and saves the binding. On upgrade, bound projects keep their version. Other legacy projects retain their data and show **Version pending** until their creator or a project manager confirms the version. The migration carries existing group selections from `vslocalization_delete_project_allowed_groups` into the new manager setting.

**What gets synchronized**

The bot maintains `README.txt` beside each version’s `lang` directory. It credits forum users who translated or reviewed included, confirmed entries without conflicts. Each contributor has one line, such as `[HansJack](https://vintagestory.top/u/hansjack)` or a plain name. Both scheduled and manual pushes can publish credits on their own.

- Sidekiq checks `main` every 15 minutes. Changes from an external PR arrive after it merges. The workspace imports source text and treats translations from the repository as confirmed. When a version has only a Chinese dictionary, contributors can import the corresponding source file in the workspace.
- Each repository version containing the source dictionary or `zh-cn.json` gets its own project and binding. Game dictionaries use `projects/game/<game-version>/assets/game/lang/zh-cn.json`. Deleting or unbinding affects the selected workspace and preserves the remote files. When a mod has a legacy workspace awaiting version confirmation, discovery of its other versions resumes after confirmation.
- Site admins can select **Push this version now** to merge the latest repository changes and publish confirmed, included, conflict-free translations for the selected binding directly to `main`. Other versions keep their normal publishing schedule.
- On the first poll at or after the publishing hour, changed, included and confirmed Simplified Chinese translations across projects go into one commit. Drafts and pending user-added keys stay on the forum. Changes confirmed after the daily run are eligible the following day. Import the full dictionary and confirm every included key before publishing the first snapshot for a new game version. Existing game snapshots accept individual corrections.
- When both sides change the same field, **Resolve sync conflicts** lets editors compare both versions and choose which one to keep. Other keys keep syncing. Entries removed upstream are archived with their history. If both language files disappear from a bound version, publishing to it pauses. **Repository sync** shows the last read, latest publishing commit and any errors.

### Diagnose a 404 with the App installed

**Repository sync** displays the last background job’s result. After a GitHub access change, the next 15-minute poll updates the status. To check the forum’s App identity immediately, run the following command at the root prompt opened by `./launcher enter app`. The container’s `/usr/local/bin/rails` wrapper runs Rails in production as the `discourse` system user, which lets local PostgreSQL peer authentication identify the correct user.

```sh
/usr/local/bin/rails runner '
  app = DiscourseVsLocalization::GithubFork.app_client
  identity = app.get("app")
  puts "App: #{identity.slug} (ID #{identity.id})"
  install = app.find_repository_installation(DiscourseVsLocalization::GithubFork::UPSTREAM)
  puts "Installation: #{install.id}, Contents: #{install.permissions.contents}"
  puts "main: #{DiscourseVsLocalization::GithubRepository.new.head}"
'
```

The first line should identify the App installed on `vscn-studio`. If `/installation` then returns 404, check that this App’s installation on the organization includes `VintageStory-Chinese-Language-Package`. The output should show `Contents: write`. After the installation ID, any failure identifies the token or branch endpoint. A commit SHA for `main` confirms that the forum can read the branch with the installation’s credentials. Repository sync status and Discourse’s `/logs` identify failures reading Git objects or writing changes.

## Submit a package PR manually

With automatic synchronization disabled, contributors can use the **Push PR** wizard.

The workspace header shows the project, languages and confirmation progress. Save, confirm and AI actions sit below it. **Project tools** contains import, add key, key management and deletion according to the user's permissions.

**Site setup**

1. Configure Discourse's GitHub login Client ID and Client Secret and enable `enable_github_logins`.
2. Register a publishing GitHub App that **Any account** can install. Grant **Contents: Read and write** under repository permissions. The app uses installation tokens and can run with webhooks disabled.
3. Set `vslocalization_github_app_slug` to the final segment of the app URL, `vslocalization_github_app_id` to its numeric App ID and `vslocalization_github_private_key` to the complete generated PEM private key.

**Contributor workflow**

1. Link GitHub under your forum account preferences. Select **Push PR**, then use the links to create a personal fork and grant the app access to it. Enter your linked username and fork repository name, then verify. The wizard remembers the verified repository name.
2. Check the mod directory under `projects/assets` and the target **mod version**. Add translator credits if needed. Preview the destination paths and change counts.
3. Select **Commit to my fork**, then **Create pull request on GitHub**. Review the diff and submit the PR to `main` in `vscn-studio/VintageStory-Chinese-Language-Package`. [Package contribution guide](https://github.com/vscn-studio/VintageStory-Chinese-Language-Package/blob/main/CONTRIBUTING.md)

The plugin builds a separate branch from upstream `main` and merges included, confirmed Simplified Chinese translations. Existing keys keep their location and spelling in that version's upstream dictionaries. New keys go into `projects/assets/<mod-directory>/<mod-version>/<actual-mod-id>/lang/zh-cn.json`. For example, Alchemy's `game:incontainer-item-potionportion-archer-weak` keeps its full name in `alchemy/lang/zh-cn.json`. The package reserves `assets/game/lang/zh-cn.json` for the base game. Other keys and existing credits are preserved. Changed previews must be refreshed. Retrying the same changes reuses the prepared branch.

An explicit prefix for the mod's own namespace is also preserved. To translate a new release, open its workspace and import that version’s language files.

The `game` PR wizard uses the workspace’s game version. For example, confirmed translations for `1.23.0-pre.2` merge into `projects/game/1.23.0-pre.2/assets/game/lang/zh-cn.json`, with credits in the same version's `assets/game/README.txt`. You can update individual entries in an existing version. Prepare a complete Chinese dictionary when submitting a new game version for the first time.

## Run the tests

Run the request, language import and AI suggestion specs from the Discourse source root.

```sh
RAILS_ENV=test LOAD_PLUGINS=1 bundle exec rake db:migrate
LOAD_PLUGINS=1 bundle exec rspec plugins/discourse-vslocalization/spec
```
