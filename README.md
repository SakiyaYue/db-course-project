# 蜜雪冰城单门店数据库应用

数据库课程项目。应用使用 Flask、Jinja、pyodbc 和 SQL Server，支持顾客下单、会员积分、店员处理订单、店长维护库存与经营查询。支付采用模拟结果。

## 阶段四 v3.0 · 数据调用与补货

[安装、运行与验证](database/phase4/README.md) · [SQL 回放](database/phase4/week14/replay.py) · [销量预测](database/phase4/week16/train_predict.py) · [预测补货](database/phase4/week17/restock.py)

第四阶段使用 Conda 环境 `db-crs-prj`，Python 3.15.2。两轮自然语言查询使用第三阶段联测库。生成模拟订单、预测和实际补货使用独立的 `TeabarDB_Phase4_Test`。入库通过 Python 和 SQL Server 演示。

## 阶段三 v2.0 验收

第三阶段的完整联测库是 `TeabarDB_Phase3_AB_Test`。安装顺序、完整回归、双会话实验、验收证据和阶段报告见[阶段三复现与交付](doc/阶段三/README.md)。

## 安装与启动

需要 Windows、SQL Server、Microsoft ODBC Driver 18，以及具有建库权限的 Windows 账号。SQL 使用 OPENJSON，要求数据库兼容级别至少为 130。命令从仓库根目录运行。

```powershell
conda activate db-crs-prj
python -m pip install -r requirements.txt
if (-not (Test-Path .env)) { Copy-Item .env.example .env }
```

按本机实例修改 `.env`。使用命名实例时，安装命令也要传相同的 `--server`，更换 ODBC 驱动时同理传 `--driver`。已有 `.env` 时直接检查配置即可。演示或部署时设置随机的 `TEABAR_SECRET_KEY`，可用 `python -c "import secrets; print(secrets.token_urlsafe(48))"` 生成。

```powershell
python database/admin/prepare_test_database.py --database TeabarDB_Phase2_Work
python run.py
```

安装脚本创建新的 Work 库，依次安装基础结构和样例、迁移到 v1.0、执行 SQL 回归、初始化 Web 账号、安装扩展和阶段三 A 对象。工具会拒绝覆盖已有库。数据库脚本与已有 v0.1 副本的迁移步骤见[迁移与恢复](doc/数据库/迁移与恢复.md)。

已有 v1.0 演示库可运行 `python database/admin/install_phase3_a.py --database TeabarDB_Phase2_Work`。历史订单核对与验收见[阶段三复现说明](doc/阶段三/README.md)。

启动后访问 [健康检查](http://127.0.0.1:5000/healthz)、[菜单](http://127.0.0.1:5000/menu) 和[登录页](http://127.0.0.1:5000/login)。演示账号和操作流程见[操作手册](doc/使用/操作手册.md)。

## 文档

[查看项目文档索引](doc/README.md)，其中包含使用手册、测试命令、数据库设计与接口说明。

## 代码入口

| 目录 | 内容 |
| --- | --- |
| [app/](app/) | Flask 应用。请求从 routes 进入，再经 services 和 dao。页面与资源在 templates 和 static。 |
| [database/](database/) | baseline 提供安装输入，admin 提供管理命令，migrations 和 regression 提供迁移与 SQL 回归。 |
| [tests/](tests/) | pytest 用例与手动验收脚本。 |
| [design/](design/) | ER 图源文件、渲染脚本和导出的图片。 |

第一阶段的独立复现和演示脚本位于 Git 标签 `v0.1`。
