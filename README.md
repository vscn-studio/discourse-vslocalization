# 复古物语本地化协作

**简体中文** | [English](README.en.md)

在 Discourse 的 `/l10n` 页面协作翻译复古物语模组，逐条编辑和确认译文，按模组查看翻译进度。

[插件仓库](https://github.com/vscn-studio/discourse-vslocalization) · [问题反馈](https://github.com/vscn-studio/discourse-vslocalization/issues) · [复古物语官方 ModDB](https://mods.vintagestory.at/)

## 参与翻译

1. 从侧栏「模组本地化」打开项目列表。可按模组名称、ID、贡献者或进度筛选，按更新时间、名称或进度排序。卡片显示模组封面、作者和进度，点击模组名称或「官方模组页面」可打开官方 ModDB 详情。「贡献者」中点击头像可查看票数、修订明细、参与项目和 AI 使用情况，点击姓名可打开论坛个人主页。
2. 点击「创建本地化」，输入游戏内模组 ID，例如 `carryon`，从模组库发行版下拉框选择版本。未收录的版本可手动输入。翻译本体时填写 `game`，确认游戏版本并选择该版本的 `assets/game/lang/en.json`。每个模组 ID 和版本组合有独立的语言文件、进度及历史。可在协作页顶部切换已有版本。
3. 创建时可选择文件，也可稍后在协作页点击「导入语言文件」。上传完整模组 ZIP 时，插件读取 `assets/<资源域>/lang/` 下与项目语言匹配的 JSON。也支持仅含 `lang/` 的 ZIP、根目录为语言文件的 ZIP，以及单个 `en.json` 或 `zh-cn.json`。缺省资源域使用项目的模组 ID。
4. 点击项目右侧的「参与协作」进入编辑页。按键名、原文或译文搜索，在词条右侧选择「保存草稿」或「确认译文」。添加扩展键时可以指定资源域，省略时使用模组 ID，例如输入 `drop-notice` 会得到 `carryon:drop-notice`。

「全部保存草稿」保存你在当前项目跨页、跨筛选编辑的内容。「全部确认」还会确认整个项目中已有译文的待确认键。其他人在本次加载后更新的译文会留待复核。版本冲突时，你可以核对最新内容后继续保存。每个改动都有独立的修订记录。

普通协作者手动添加的键等待纳入。项目创建者、站点管理员和配置的管理群组成员可打开「管理用户新增键」，按添加者筛选，逐项勾选或取消。勾选的键进入协作列表、项目进度和 AI 批量翻译。取消勾选会保留译文、确认状态和历史，重新勾选即可恢复。管理者手动添加的键、文件导入的新键及升级前已有的键默认纳入。

**进度按已确认键数占全部键数的比例计算。** 发布包中已有的译文先进入「待确认」。空项目列在「进行中」，全部键经确认后归入「已完成」。修改已确认的译文并保存为草稿后，该键需要重新确认。「项目详情」可分别查看语言键总数、已有译文数和已确认数。

词条的「修订历史」记录新增、导入、编辑、确认和恢复操作，可查看作者、时间及改动前后的内容。恢复旧版会追加一条修订。两人同时修改同一键时，后保存的人可以核对最新版本，保留自己的输入继续编辑。

原文和译文可以分次上传。导入会添加新键、补全已有键的空白字段，并在修订历史中记录上传者。重复上传相同内容会跳过已有键。ZIP 最大 128 MiB，单个 JSON 最大 8 MiB。

公开站点的访客可查看项目和历史。模组列表显示每个模组最近更新且符合筛选条件的版本。已激活、可正常发言的登录用户可创建项目、导入、编辑和确认译文。获授权群组可在协作页点击「删除项目」，永久删除当前版本在论坛上的语言键和修订历史。

### 贡献者与 AI 统计

每位可参与编辑的玩家都可以对其他贡献者投一票，赞成为 +1，反对为 −1。再次点击同一方向撤票，点击另一方向改票。点击票数可查看投票人。头像网格默认按净支持票排列，同票时贡献次数多的在前。

AI 占比按提交次数计算。分子包括批量 AI 草稿、原样采用的单条建议和修改建议后保存的译文。分母为有来源记录、实际写入了新译文的提交。导入、恢复、仅修改原文和仅确认不计入。详情另列成功的单条 AI 请求、其中对已有译文的校对请求，以及玩家确认和确认时修改译文的次数。

例如，4 次有来源记录的译文提交中有 1 次使用站内 AI，详情显示 **25%（1/4）**。升级前的批量 AI 草稿也计入。来源未知的旧译文单独列出，站外工具的使用无法识别。没有已知来源的译文时显示「暂无可计算 AI 占比的译文提交」。

## 安装并启用

需要 Discourse `2026.5.0` 或更新版本。语言文件直接在本站导入。启用 `discourse-vsmod` 时，插件优先从其本地目录和已同步的项目快照读取模组名称、作者、封面及版本。找不到对应记录时，Sidekiq 才从官方 ModDB 补取。

### Docker 部署

部署服务器能访问插件仓库后，在 Discourse 部署目录的 `containers/app.yml` 中将克隆命令加入已有的 `hooks.after_code`。

```yaml
hooks:
  after_code:
    - exec:
        cd: $home/plugins
        cmd:
          - git clone https://github.com/vscn-studio/discourse-vslocalization.git
```

标准 Docker 部署使用以下命令重建容器。

```sh
cd /var/discourse
./launcher rebuild app
```

### 开发环境

从 Discourse 源码根目录克隆插件。已有本地源码时，可直接将插件目录放在 `plugins/discourse-vslocalization`，然后从迁移命令开始执行。迁移完成后重启 Rails、前端开发服务器和 Sidekiq。

```sh
git clone https://github.com/vscn-studio/discourse-vslocalization.git plugins/discourse-vslocalization
RAILS_ENV=development bundle exec rake db:migrate
```

## 站点设置

在后台搜索 `vslocalization`，开启 `vslocalization_enabled` 即可访问 `/l10n`。来源语言和目标语言使用游戏语言文件名中的代码，两个代码须不同。项目在创建时保存语言对。

| 站点设置                                       | 默认值   | 用途                                  |
| ---------------------------------------------- | -------- | ------------------------------------- |
| `vslocalization_enabled`                       | `false`  | 启用协作页面、接口和文件导入          |
| `vslocalization_project_manager_groups` | `admins` | 可确认旧项目版本、管理新增键及删除版本项目的群组 |
| `vslocalization_source_language`               | `en`     | 新项目的来源语言                      |
| `vslocalization_target_language`               | `zh-cn`  | 新项目的目标语言                      |
| `vslocalization_repository_sync_enabled` | `false` | 自动从汉化包的 `main` 导入，并由机器人每天直接提交已确认译文 |
| `vslocalization_repository_push_hour_utc` | `0` | 每天写回的 UTC 小时（0 至 23），默认对应北京时间 08:00 |
| `vslocalization_github_app_slug` | 空 | 手动 Fork 向导使用的 GitHub App 短名 |
| `vslocalization_github_app_id` | 空 | GitHub App 的数字 ID |
| `vslocalization_github_private_key` | 空 | GitHub App 的完整 PEM 私钥 |
| `vslocalization_ai_enabled`                    | `true`   | 社区 AI 和个人 AI 的总开关 |
| `vslocalization_community_ai_suggestions_enabled` | `true` | 允许「AI 翻译与校对」使用社区模型 |
| `vslocalization_community_ai_bulk_enabled` | `false` | 允许「一键全部 AI 翻译」使用社区模型 |
| `vslocalization_ai_bulk_concurrency` | `4` | 每个新批量翻译任务的并发请求上限，可设为 1 至 4 |
| `vslocalization_ai_prompt`                     | 空       | 补充译文风格和校对要求                |
| `vslocalization_ai_glossary`                   | 空       | 术语对照，每行一组，例如 `ingot = 锭` |

开启 `vslocalization_ai_enabled` 后，玩家默认使用「社区 AI」，由 Discourse AI 的 `ai_default_llm_model` 提供翻译。玩家也可以点击协作页「一键全部 AI 翻译」旁的齿轮，切换到「个人 AI」。选择 OpenAI 兼容接口或 Anthropic Messages，填写公网 HTTPS API 地址（例如 `https://api.openai.com/v1`）、模型 ID 和自己的 API 密钥。点击「测试连接」可用当前输入向模型发送一条简短测试，点击「保存设置」后对自己的单条建议和批量任务生效。个人模式可在社区模型尚未配置时使用。

个人密钥在服务端加密保存。编辑已保存的配置时，密钥留空即可沿用，更换地址或协议后需重新输入。所选模型会收到语言对、模组 ID、语言键、原文、当前译文和站点的提示词及术语表。个人模式可以补充自己的提示词和术语。「AI 翻译与校对」将建议填入编辑框，由玩家检查后保存或确认。

「一键全部 AI 翻译」处理整个项目中有原文且译文为空的键。短词条每组最多 24 个，键名与原文合计最多 4 KiB，每组共用发起者当前配置的一份提示词和词典。超出长度的单个词条单独翻译。模型返回的译文按编号匹配，缺失、重复或无效的结果会逐条重试一次。

Sidekiq 默认可同时翻译最多 4 组词条，实际并发数取决于可用的后台工作线程。社区 AI 和个人 AI 都使用站点的并发上限。服务商频繁限流时，可调低上限后重试未译词条。

每组返回后立即保存并更新进度。每条译文都有独立的待确认草稿和发起者署名的修订记录，等待期间经人工修改的键会跳过。后台迟迟未领取时，发起者打开协作页即可自动接续原任务。遇到密钥、额度、网络或服务故障时，页面显示原因，修正后点击「重试未译词条」继续。

社区模型默认仅用于逐条翻译与校对。个人 AI 可以用于逐条和批量翻译。批量任务的发起者或站点管理员可以点击「停止批量翻译」。已保存的草稿和修订历史会保留，正在请求的译文即使随后返回也会丢弃。点击「继续翻译未译词条」可处理剩余词条。

### 英译简中配置示例

| 站点设置 | 填入的内容 |
| --- | --- |
| `vslocalization_ai_prompt` | [翻译与校对提示词](localization-AI-prompt.txt) |
| `vslocalization_ai_glossary` | [英译简中游戏术语表](localization-AI-glossary.txt) |

把文件正文填入对应设置。每次翻译请求都会发送这两项设置的全文。模型上下文较小时，可只选术语表中相关的主题段落。方括注记用于辨义，例如矿石 `bauxite` 是“铝土矿”，加工后的 `crushed bauxite` 是“粉碎的铝土矿”。

提示词也包含游戏格式的示例，如 `Temperature: {0:0.#}°C` 译为 `温度：{0:0.#}°C`。术语依据汉化包的分类词表、本体和模组语言文件整理。[复古物语译名标准化](https://vscn-studio.github.io/VintageStory-Chinese-Language-Package/docs/terminology/)

## 与汉化包双向同步

启用后，玩家使用论坛账号编辑并确认译文，Sidekiq 负责与汉化包 `main` 同步。玩家无需关联 GitHub 账号、创建 Fork 或提交 PR。[汉化包仓库](https://github.com/vscn-studio/VintageStory-Chinese-Language-Package)

**管理员配置**

1. 更新插件并运行数据库迁移，确保 Sidekiq 正常运行。
2. 在 GitHub App 的仓库权限中将 **Contents** 设为 **Read and write**，将 App 安装到 `vscn-studio/VintageStory-Chinese-Language-Package`。如果 `main` 有强制 PR 或其他分支规则，请在适用规则中允许该 App 直接提交。自动同步使用安装令牌，可关闭 Webhook。
3. 在论坛后台填写 `vslocalization_github_app_id`（数字 App ID）和 `vslocalization_github_private_key`（完整 PEM 私钥），启用 `vslocalization_enabled` 和 `vslocalization_repository_sync_enabled`。需要调整写回时间时，修改 `vslocalization_repository_push_hour_utc`。
4. 管理员在「仓库同步」中核对当前版本的目录并保存绑定。升级时，已有绑定的项目沿用其版本，其他旧项目保留数据并显示「待确认版本」。创建者或项目管理者可在协作页顶部确认。旧设置 `vslocalization_delete_project_allowed_groups` 中的群组会迁移到新的项目管理群组设置。

**同步规则**

机器人在每个版本的 `lang` 目录旁维护 `README.txt`，按该版本已纳入、已确认且无冲突词条的翻译和确认记录追加论坛署名。每人一行，社区成员写为 `[HansJack](https://vintagestory.top/u/hansjack)`，其他已有署名可只写名字。定时同步和「立即推送此版本」均可单独补交署名。

- 后台每 15 分钟检查一次 `main`。其他来源的 PR 合并后，其原文和译文会在后续轮询中导入，仓库已有的译文视为已确认。只有中文文件的项目可在协作页补充导入对应版本的原文。
- 仓库中含来源语言文件或 `zh-cn.json` 的每个模组版本分别建立项目和绑定。本体路径为 `projects/game/<游戏版本>/assets/game/lang/zh-cn.json`。删除或解除绑定仅作用于当前版本；远端文件保留。如果同一 ID 仍有升级前的待确认项目，确认它的版本后，后台再发现其他版本。
- 站点管理员可在协作页点击「立即推送此版本」。机器人先合并仓库变化，然后将当前绑定版本中已纳入、已确认且无冲突的译文提交到 `main`。其他版本仍按原计划推送。
- 每天在设定时刻后的首次轮询中，机器人会把所有绑定项目里已纳入、已确认且有变更的简体中文译文合并为一次提交。草稿和待纳入键留在论坛。当天汇总之后确认的译文进入次日提交。新游戏版本应先导入完整词典并确认所有纳入键，再发布第一份本体快照；已有本体中文文件支持逐条更新。
- 在两边修改了同一个字段时，协作页显示「处理同步冲突」。协作者逐项对照后可保留论坛内容或采用仓库内容。其余键照常同步。仓库移除的键会从协作列表归档并保留历史；绑定版本的原文与译文文件均被删除时，机器人暂停向该版本写回。同步状态、错误与最近一次提交可在「仓库同步」中查看。

### 排查已安装 App 仍显示 404

「仓库同步」显示最近一次后台任务的结果。调整 GitHub 授权后，下一次 15 分钟轮询会更新状态。要立即核对论坛使用的 App，可在 `./launcher enter app` 打开的 root 提示符下运行以下只读检查。容器自带的 `/usr/local/bin/rails` 会以 `discourse` 系统用户启动生产环境，使本机 PostgreSQL 的 peer 认证使用正确的身份。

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

第一行应显示安装在 `vscn-studio` 的 App。若接着在 `/installation` 收到 404，请在组织的 GitHub App 安装设置中核对该 App 获准访问的仓库是否包含 `VintageStory-Chinese-Language-Package`。输出应显示 `Contents: write`。若已列出安装 ID，接下来的错误会标明签发令牌或读取分支的接口。若输出了 `main` 的提交 SHA，说明论坛能以这个安装的身份读到分支；后续 Git 对象或写入错误可在同步状态和 Discourse 的 `/logs` 中查看。

## 手动提交 PR

自动同步关闭时，协作页提供原有的「推送 PR」向导。

协作页顶部显示模组、语言方向和确认进度。常用的保存、确认和 AI 操作位于进度下方。「项目工具」中可以导入文件、添加语言键、管理新增键或删除项目，具体操作取决于用户权限。

**管理员配置**

1. 在 Discourse 配置 GitHub 登录的 Client ID 和 Client Secret，并开启 `enable_github_logins`。
2. 在 GitHub 注册用于推送的 GitHub App，允许 **Any account** 安装，仓库权限 **Contents** 选择 **Read and write**。本流程使用安装令牌，可关闭 Webhook。
3. 在论坛后台填写 `vslocalization_github_app_slug`（App 主页 URL 最后一段）、`vslocalization_github_app_id`（数字 App ID）和 `vslocalization_github_private_key`（生成的完整 PEM 私钥）。

**玩家操作**

1. 在论坛「偏好设置 → 账户」关联 GitHub。打开协作页的「推送 PR」，使用向导中的链接创建个人 Fork 并授权 GitHub App 访问该 Fork。填入已关联的用户名和实际仓库名，点击「验证我的 Fork」。验证成功后会记住仓库名。
2. 核对 `projects/assets` 下的模组目录名和目标**模组版本**。若需追加署名，可填入实际译者姓名。点击「预览变更」，检查目标仓库、文件路径和改动数量。
3. 点击「提交到我的 Fork」，再点击「前往 GitHub 创建 PR」。在 GitHub 核对差异并提交。目标为 `vscn-studio/VintageStory-Chinese-Language-Package` 的 `main`。[汉化包贡献指南](https://github.com/vscn-studio/VintageStory-Chinese-Language-Package/blob/main/CONTRIBUTING.md)

每次提交从上游 `main` 建立独立分支。插件仅合并已纳入且已确认的简体中文键。已有键沿用该版本上游词典中的位置和拼写。新键写入 `projects/assets/<模组目录>/<模组版本>/<实际模组ID>/lang/zh-cn.json`。例如 Alchemy 的 `game:incontainer-item-potionportion-archer-weak` 保留完整键名，写在 `alchemy/lang/zh-cn.json` 里。汉化包的 `assets/game/lang/zh-cn.json` 由游戏本体独占。其他键和原有译者署名会保留。预览后内容变化时需要重新预览，相同变更可重用已准备的分支。

原文件显式写出的本模组前缀也会保留。翻译新版时，请打开该版本的项目并导入对应语言文件。

本体项目 `game` 的 PR 使用当前协作页的游戏版本。例如 `1.23.0-pre.2` 的已确认译文合并到 `projects/game/1.23.0-pre.2/assets/game/lang/zh-cn.json`，署名写入同版本的 `assets/game/README.txt`。向已有版本提交时可以只更新部分词条。首次提交一个新游戏版本时，应准备该版本的完整中文词典。

## 运行测试

在 Discourse 源码根目录运行插件的请求、语言文件导入和 AI 建议测试。

```sh
RAILS_ENV=test LOAD_PLUGINS=1 bundle exec rake db:migrate
LOAD_PLUGINS=1 bundle exec rspec plugins/discourse-vslocalization/spec
```
