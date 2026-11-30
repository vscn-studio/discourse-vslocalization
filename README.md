# 复古物语本地化协作

**简体中文** | [English](README.en.md)

在 Discourse 的 `/l10n` 页面协作翻译复古物语模组，逐条编辑和确认译文，按模组查看翻译进度。

[插件仓库](https://github.com/vscn-studio/discourse-vslocalization) · [问题反馈](https://github.com/vscn-studio/discourse-vslocalization/issues) · [复古物语官方 ModDB](https://mods.vintagestory.at/)

## 参与翻译

1. 从侧栏「模组本地化」打开项目列表。可按模组名称、ID、贡献者或进度筛选，按更新时间、名称或进度排序。在「贡献者」中搜索用户名，可查看修订次数和参与项目数。
2. 点击「创建本地化」，输入游戏内模组 ID，例如 `carryon`。每个 ID 对应一个项目，不区分大小写。已有项目可直接打开。
3. 插件从官方 ModDB 的最新模组发布包导入原文和译文。如果模组尚未收录、缺少所选语言的词条或导入失败，可手动添加语言键，也可点击「重新导入」。
4. 点击项目右侧的「参与协作」进入编辑页。按键名、原文或译文搜索，在词条右侧选择「保存草稿」或「确认译文」。添加扩展键时可以指定资源域，省略时使用模组 ID，例如输入 `drop-notice` 会得到 `carryon:drop-notice`。

**进度按已确认键数占全部键数的比例计算。** 发布包中已有的译文先进入「待确认」。空项目列在「进行中」，全部键经确认后归入「已完成」。修改已确认的译文并保存为草稿后，该键需要重新确认。「项目详情」可分别查看语言键总数、已有译文数和已确认数。

词条的「修订历史」记录新增、导入、编辑、确认和恢复操作，可查看作者、时间及改动前后的内容。恢复旧版会追加一条修订。两人同时修改同一键时，后保存的人可以核对最新版本，保留自己的输入继续编辑。

公开站点的访客可查看项目和历史。已激活、可正常发言的登录用户可创建项目、编辑和确认译文。自动导入记在系统账号名下，贡献者列表统计用户的实际修订。

## 安装并启用

需要 Discourse `2026.5.0` 或更新版本。自动导入由 Sidekiq 执行，服务器需能访问 `mods.vintagestory.at` 和 `moddbcdn.vintagestory.at`。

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

| 站点设置                         | 默认值  | 用途                                      |
| -------------------------------- | ------- | ----------------------------------------- |
| `vslocalization_enabled`         | `false` | 启用协作页面、接口和后台导入              |
| `vslocalization_source_language` | `en`    | 新项目的来源语言                          |
| `vslocalization_target_language` | `zh-cn` | 新项目的目标语言                          |
| `vslocalization_ai_enabled`      | `false` | 启用逐键 AI 翻译与校对                    |
| `vslocalization_ai_prompt`       | 空      | 补充译文风格和校对要求                    |
| `vslocalization_ai_glossary`     | 空      | 术语对照，每行一组，例如 `ingot = 金属锭` |

使用 AI 时，先启用 Discourse AI 并设置其默认模型 `ai_default_llm_model`，再开启本插件的 AI 选项。「AI 翻译与校对」会把模组 ID、语言键、原文和当前译文连同语言对、提示词及术语表发给该模型。建议填入编辑框，由贡献者检查后保存或确认。

工作区顶部的「推送」按钮为 GitHub Pull Request 预留，当前处于禁用状态。

## 运行测试

在 Discourse 源码根目录运行插件的请求、语言文件导入和 AI 建议测试。

```sh
RAILS_ENV=test LOAD_PLUGINS=1 bundle exec rake db:migrate
LOAD_PLUGINS=1 bundle exec rspec plugins/discourse-vslocalization/spec
```
