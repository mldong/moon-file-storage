# moon-file-storage

x-file-storage 的 MoonBit 等价物：一个存储端口、一份平台契约、多个后端适配。业务代码只认识
`Service`，换后端就是换一个 `Platform`。

依赖面刻意收窄：HTTP 传输用 `mldong/moon-hutool` 的 `http` 包（可注入端口 + 官方
`moonbitlang/async/http` 薄适配），摘要与日期时间同出一库；各家协议的客户端（S3／七牛 Kodo／
阿里云 OSS／腾讯 COS／华为 OBS）是本生态位里的自研件，各自独立成仓。

| 模块 | 装什么 |
|---|---|
| `mldong/moon-file-storage` | 数据模型、`Platform` 与 `Recorder` 两个端口、`Service` 门面 |
| `mldong/moon-file-storage-local` | 本机磁盘后端 |
| `mldong/moon-file-storage-s3` | S3 与 S3 兼容端点的后端适配 |
| `mldong/moon-file-storage-qiniu` | 七牛 Kodo 的后端适配 |
| `mldong/moon-file-storage-ftp` | FTP 后端适配（长连接自拨、`..` 与 CR/LF 在拨号前拒）；FTPS 走显式 `AUTH TLS`（`tls` 开关＋`trust_pem_file`） |
| `mldong/moon-file-storage-oss` | 阿里云 OSS 的后端适配（原生 V4 签名与虚主机寻址；canned ACL 那一族报 false） |
| `mldong/moon-file-storage-cos` | 腾讯云 COS 的后端适配（`q-sign-*` 签名、虚主机寻址、原生 ACL） |
| `mldong/moon-file-storage-obs` | 华为云 OBS 的后端适配（V4 签名、虚主机寻址、原生 ACL） |
| `mldong/moon-file-storage-recorder-file` | 把上传记录落成本机 JSON Lines |
| `mldong/moon-file-storage-verify` | 那份平台契约正文，新平台照着写一条腿 |
| [`mldong/moon-s3`](https://github.com/mldong/moon-s3) | S3 客户端与 Signature V4 签名（独立仓） |
| [`mldong/moon-kodo`](https://github.com/mldong/moon-kodo) | 七牛 Kodo 原生协议客户端：上传令牌、两族请求签名、表单与分块上传、对象族（独立仓） |
| [`mldong/moon-oss`](https://github.com/mldong/moon-oss) | 阿里云 OSS 原生协议客户端：V4 签名、虚主机寻址、对象族／分片／预签名／ACL（独立仓） |
| [`mldong/moon-cos`](https://github.com/mldong/moon-cos) | 腾讯 COS 原生协议客户端：`q-sign-*` 签名、虚主机寻址、对象族／分片／预签名／原生 ACL（独立仓） |
| [`mldong/moon-obs`](https://github.com/mldong/moon-obs) | 华为 OBS 原生协议客户端：V4 签名（头名钉 `x-amz-*`）、虚主机寻址唯一一档、对象族／分片／预签名／ACL（独立仓） |

## 集成平台进度

状态符号：**☑** 已验证——正向／负向／回归三档都在那条腿上真跑过；**☐** 还没做；**✗** 明确不支持——
协议或参考件里没有这一族，被问到就响亮拒绝。判据都来自同一份契约正文
（`mldong/moon-file-storage-verify`），档位是 `moon test --target wasm -j 1`；"分片"要五步全过，
"存在"要存在性与取回两项全过。契约里"预签名"这一格按各家签得出来的动词实测：签得出的腿要把 URL
形状钉住，签不出的腿要响亮拒绝——两边都不许静默过关。

| 平台 / 接入路径 | 集成方式 | 载体 | 上传 | 下载 | 删除 | 存在 | 列举 | 分片 | 预签名 | 复制 | 移动 | ACL | Metadata |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 本机磁盘 | 自研适配 | 本仓 | ☑ | ☑ | ☑ | ☑ | ☑ | ☑ | ✗ | ☑ | ☑ | ✗ | ✗ |
| S3 兼容端点 | 自研 SDK | [moon-s3](https://github.com/mldong/moon-s3) | ☑ | ☑ | ☑ | ☑ | ☑ | ☑ | ☑ | ☑ | ☑ | ✗ ① | ☑ |
| 七牛 Kodo | 自研 SDK | [moon-kodo](https://github.com/mldong/moon-kodo) | ☑ | ☑ | ☑ | ☑ | ☑ | ☑ | ☑ ② | ☑ | ☑ | ✗ | ☑ |
| FTP | 第三方件 | [PaiGack/moonbit_ftp](https://github.com/PaiGack/moonbit_ftp) | ☑ ③ | ☑ | ☑ | ☑ | ☑ | ✗ | ✗ | ✗ | ☑ | ✗ | ✗ |
| 阿里云 OSS | 自研 SDK | [moon-oss](https://github.com/mldong/moon-oss) | ☑ | ☑ | ☑ | ☑ | ☑ | ☑ | ☑ ④ | ☑ | ☑ | ✗ ⑤ | ☑ |
| 腾讯云 COS | 自研 SDK | [moon-cos](https://github.com/mldong/moon-cos) | ☑ | ☑ | ☑ | ☑ | ☑ | ☑ | ☑ ⑥ | ☑ | ☑ | ☑ ⑦ | ☑ |
| 华为云 OBS | 自研 SDK | `moon-obs`（独立仓） | ☑ | ☑ | ☑ | ☑ | ☑ | ☑ ⑧ | ☑ ⑨ | ☑ | ☑ | ☑ ⑩ | ☑ |

角标说明：

1. S3 兼容端点的 ACL 记 ✗ 而不是 ☐：`GET /key?acl` 通，`PUT /key?acl` 在 MinIO 上回 501
   `NotImplemented`，而同一请求换错密钥回 403——拒的是这个操作，不是请求形状或签名。适配层按端点
   声明能力（`supports_acl`），关着就在发出请求之前 `NotSupported`；换成真支持 canned ACL 的端点，
   接入方把开关打开，那一格才改记 ☑。
2. 原生 Kodo 只签 GET（参照实现如此）；PUT 那一档由上传令牌承担（`Auth::upload_token`），
   不是预签名 URL——所以这一格给 ☑ 而不同 S3 那行的两个动词。
3. FTP 这行记的是接入完成（2026-11-01）：载体库 0.2.3 曾把连接的本机地址当成对端地址存
   （[PaiGack/moonbit_ftp#1](https://github.com/PaiGack/moonbit_ftp/issues/1)），非自环服务端上数据通道
   拨回客户机自己，当时靠适配层硬钉 `disable_epsv` + `trust_pasv_ip` 借来可用性；上游 0.2.5 修复后
   开关已摘、适配层全走默认档，同一份契约正文在真服务端复跑绿。五个 ✗ 是 FTP 的协议射程——
   参照实现同样只给 `sameMove`。
4. OSS 那一格两档都真跑过：免凭据 GET 回 200，按签好的 PUT 直传也回 200 并读得回尺寸——
   不像 Kodo 那行只有 GET 是真的。
5. OSS 的 ACL 记 ✗ 有两条实测：`x-oss-object-acl: public-read` 被桶侧拒（403 `AccessDenied /
   Put public object acl is not allowed`，`private` 才收），而读回来的 grant 是 `default` 不是
   `private`——契约那三档 canned 名与 OSS 的取值面本就不同名，兑不了现，所以适配层在发出任何请求
   之前就 `NotSupported`，不拿一条服务端 403 冒充"这次请求失败"。
   同一条腿还量出：`HEAD` 打不存在的键**只回状态码 404、没有 XML 正文**，判"不存在"因此看状态码。

6. COS 那一格两档也都真跑过（免凭据 GET 回 200 并逐字节相同、按签好的 PUT 直传回 200 且
   `HEAD` 读得回同一尺寸），但与 OSS 那行多两条限定：预签名串**绑域名**——原生默认把 `Host`
   算进签名，签虚主机那条换到自定义域名上取当场 403，只有不签 `Host` 的那条能跨域名用，
   而后者还没端上公开面；有效期**没有上限档**（实测 604801 秒照样签得出），本地只拒
   "窗口本身不成立"，不替端点自创一个顶。
7. COS 的 ACL 记 ☑ 与 OSS 那格正相反，凭的是两发实测：写 `public-read` 之后匿名 GET 真回
   200、改回 `private` 之后同一发回 403——所以这格兑得了现，不在接入层预先 `NotSupported`。
   但**对象级 `public-read-write` 端点不收**（400 `InvalidArgument`，原文还把 valid 拼成
   `invliad`），三档 canned 在 COS 的对象预设里只兑两档；这一档照原样透出服务端错误，
   不在本地猜档位。同一条腿也量到 `HEAD` 打不存在的键只回 404、无正文、`TraceId` 不在场，
   判"不存在"与 OSS 那格同一把尺（只看状态码）。

8. OBS 的分片下限是 **100KiB**，不是 AWS 那家的 5MiB（真桶实测：非末片 100KiB 过、99KiB 与
   50KiB 都回 400 `EntityTooSmall`）。契约正文那份用的是 5MiB 一档，本来就在下限之上，所以
   这条腿不需要为正文改任何参数；那两条边界读数由这条腿自己各量一发（拒的那一发要走端口透出
   成 `Platform`，不许折叠成"成功"或"不存在"）。
9. OBS 那一格两档都真跑过（免凭据 GET 回 200 并逐字节相同、按签好的 PUT 直传回 200）。两条限定：
   有效期 **1..604800 秒**由签名层在本地把关、越界就地 `InvalidInput`（与 COS 那行"没有文档数字"
   相反）；`Host` 必入签（`X-Amz-SignedHeaders=host`），所以预签名串**绑域名**——自定义域名那一格
   因此不放开（还有第二条：测试桶的 443 证书没绑那个名，https 撞 TLS 名称不匹配，而本 SDK 只拼
   `https://`）。"过期窗口"那一格由本条腿现量：**回 403**，但回体里**没有** `expired` 那个词
   （COS 那家有）——所以断言只钉状态码，不钉文案。
10. OBS 的 ACL 记 ☑，凭的是三发实测：写 `public-read` 之后匿名 GET 真回 200 且逐字节相等、
    改回 `private` 之后同一发回 403——**生效且可逆**；原生面**允许匿名请求**（那一发 403 是 ACL
    的答案，不是 S3 兼容面那种 `400 NotSupportAnonymous`），所以公开读 URL 在原生面是真能打开的
    链接。对象级 `public-read-write` 这一档 OBS **收**（读回三条 grant），与 COS 的 400 相反；
    坏取值回 400 `InvalidArgument`，原样透出、不在本地预拒。与 OSS 那格记 ✗ 相反，两家都是各自
    量出来的，不是照抄同号那一格。

还有一条判据上的更正值得留在表边：共享正文一度用 `!same_copy || !same_move` 把复制与移动捆在同一个
断言臂里，只声明其中一族的平台会被误判成"拒绝姿势不对"；现在按能力位逐族走。

表上没有"寻址风格"这一列，有一条实测事实只能留在表边：**OBS 只有 virtual-hosted**——path 风格的
对象请求一律 403 `VirtualHostDomainRequired`（带正文），所以端口不给"寻址风格"开关，SDK 的
`path_style_url` 本身永远响亮拒绝，`get_file` 收到不属于本平台域名的 URL 在**发出任何请求之前**
就 `InvalidInput`。

还有几条验证通道不在这张表里，住的地方也不同：按能力位全声称"没有"的那条在本仓
（`verify/refuse_contract`，把 ✗ 一侧的拒绝姿势钉住）。拒写 canned ACL 的那条与按 Host 分桶寻址的那条
住在 [`moon-s3`](https://github.com/mldong/moon-s3) 仓的 live 测试里，各自一组 env
（`S3_ACL_REFUSE_*` 与 `S3_VHL_*`）——它们现在**每轮 CI 都真跑**：那条仓的 job 会下载一台一次性 MinIO
进程并起在 `MINIO_DOMAIN=localhost` 上。只剩"公网可达的虚主机端点"那一档（`S3_VHOST_*`）仍只能本机跑，
不起对应端点时它打 `SKIP IS NOT A PASS`；canned ACL 的 ☑ 一侧（收写入的端点）在本仓契约里，
OSS 这条腿的 live 档住在 [`moon-oss`](https://github.com/mldong/moon-oss) 仓（一组 `OSS_*` env，
CI 每轮真打真桶），本仓 `verify/oss_contract` 那份是同一篇正文换载体——CI 不带凭据时它响亮 SKIP，
带齐时（给进程注入 `OSS_AK`/`OSS_SK`/`OSS_BUCKET`/`OSS_REGION` 四个 env）走完整篇并当场拒掉
"无令牌／改签名／改有效期"三发 403。
S3 的 canned ACL 档另读 `S3_ACL_*` 三个变量，CI 不带凭据 ⇒ 同样响亮跳过。
COS 这条腿同形：live 档住在 [`moon-cos`](https://github.com/mldong/moon-cos) 仓（一组 `COS_*` env，
CI 每轮真打真桶），本仓 `verify/cos_contract` 是同一篇正文换载体；主契约用虚主机派生域名，
`COS_DOMAIN` 可选：给了就额外跑自定义域名 + http 预签名寻址档，不给则那一条单独打 `SKIP IS NOT A PASS`。
OBS 这条腿同形：live 档住在 [`moon-obs`](https://github.com/mldong/moon-obs) 仓（一组 `OBS_*` env，
CI 每轮真打真桶），本仓 `verify/obs_contract` 是同一篇正文换载体；`OBS_DOMAIN` 同样用于自定义域名 + http 寻址档，
未给时该档单独 SKIP。本仓这条 CI 不带凭据，所以两条腿在这里只剩"响亮 SKIP"——真端点证据由各自仓 CI 与带凭据的本机跑提供。

## 最小用法

下面的 `import { … }` 块写进消费工程的 `moon.pkg`；直接贴进 `.mbt` 会报 `[E3001] Invalid import declaration here`。

```moonbit
import {
  "mldong/moon-file-storage/model",
  "mldong/moon-file-storage/storage",
  "mldong/moon-file-storage-local/local",
  "mldong/moon-file-storage-recorder-file/file" @record,
  "moonbitlang/async",
  "moonbitlang/async/fs",
  "moonbitlang/async/io",
  "moonbitlang/core/encoding/utf8",
}
```

```moonbit
struct ReadmeRootSink {
  bytes : Array[Byte]
}

fn ReadmeRootSink::new() -> ReadmeRootSink {
  ReadmeRootSink::{ bytes : [], }
}

pub impl @io.Writer for ReadmeRootSink with fn write_once(
  self,
  data : Bytes,
  offset~ : Int32,
  len~ : Int32,
) -> Int32 {
  for index in offset..<(offset + len) {
    let _ = self.bytes.push(data[index])
  }
  len
}

pub extend ReadmeRootSink with @io.Writer::{ write, write_once, write_reader }

async fn readme_root_flow(root : String) -> String raise {
  let platform = @local.LocalPlatform::new(@local.LocalConfig::{
    platform: "local-1",
    root_dir: root,
    domain: "https://files.example.invalid",
    base_path: "uploads",
  })
  let recorder = @record.FileRecorder::new(@record.FileRecorderConfig::{
    root_dir: root + "/records",
  })
  let service = @storage.Service::new([platform], recorder)
  let intent = @model.FileInfo::draft("local-1", "uploads", "note.txt", "txt")
  let saved = service.save(
    intent,
    @model.UploadSource::Bytes(@utf8.encode("hello from moon-file-storage")),
  )
  let sink = ReadmeRootSink::new()
  service.download(saved, sink)
  let text = @utf8.decode_lossy(Bytes::from_array(sink.bytes))
  let removed = service.delete(saved)
  assert_true(text == "hello from moon-file-storage")
  assert_true(removed)
  saved.url
}

async test "本机那条腿能存能取，URL 由存储回给你" {
  let root = @fs.tmpdir(prefix="moonfs-readme") catch {
    err => fail("tmpdir: " + err.to_string())
  }
  let _ = @fs.mkdir(root, recursive=true, allow_exist=true) catch {
    err => fail("mkdir: " + err.to_string())
  }
  let url = readme_root_flow(root)
  assert_eq(url, "https://files.example.invalid/uploads/note.txt")
  let _ = @fs.rmdir(root, recursive=true) catch {
    err => println("cleanup raised " + err.to_string())
  }
}
```

`FileInfo` 交给存储的是意图（哪个平台、哪个前缀、叫什么名），存储把 `path`、`url`、`size`
填回来，`Service` 再盖上创建时间并落一条记录——后面凭 URL 找回对象走的就是那条记录。

## 装法

### 安装到自己的项目

使用库不需要克隆本仓。在本仓以外的目录创建消费工程，再进入含 `moon.mod` 的模块目录安装：

```bash
moon new storage-demo
cd storage-demo
moon add mldong/moon-file-storage
moon add mldong/moon-file-storage-local
moon add mldong/moon-file-storage-recorder-file
moon add moonbitlang/async@0.22.7
```

已有项目可跳过创建步骤，进入自己的模块目录执行上述 `moon add`；若项目使用 `moon.work`，
应进入实际使用本库的成员模块目录，不在工作区根目录执行。

接其余六家再各加一层：`mldong/moon-file-storage-s3`（配 `mldong/moon-s3`）、
`mldong/moon-file-storage-qiniu`（配 `mldong/moon-kodo`）、
`mldong/moon-file-storage-ftp`（配第三方件 `PaiGack/ftp`；FTPS 走本件的 `tls`／`trust_pem_file` 两开关）、
`mldong/moon-file-storage-oss`（配 `mldong/moon-oss`）、`mldong/moon-file-storage-cos`（配 `mldong/moon-cos`）、
`mldong/moon-file-storage-obs`（配 `mldong/moon-obs`）。
代次现读各模块 `moon.mod` 的 `version`。工具链：moonc 0.10.22 或更新（本仓用到 `radix=` 命名参数；CI 每轮装 latest）。
你的包若收到 `... does not declare supported_targets` 警告（依赖的包声明了它），
在自己的 `moon.pkg` 里补同款一行即可。

装完先跑一遍 `moon check --target wasm`：它照你 `moon.pkg` 里那份 import 真解析一次，少一条就报
"containing module is not imported"。`moonbitlang/async` 当前会替自己发三条
`depends on experimental package moonbitlang/core/async` 告警——那三条由 async 自己的包发出，
消费侧 `allow-experimental-packages` 压不掉，不是你的配置错了；本仓 CI 的零警告闸按同一口径
只剔这一种形状（判据在 `scripts/own-warn.sh`）。

### 克隆源码并验证

本仓是 `moon.work` 工作区。以下命令在另一目录克隆源码，再进入仓库根目录检查、构建、测试与运行
示例；无需执行上面的 `moon add`，成员模块已有依赖声明。

```bash
git clone https://github.com/mldong/moon-file-storage.git
cd moon-file-storage
moon update
moon check --target wasm --no-render
moon build --target wasm --no-render
moon test --target wasm -j 1 --no-render
moon run --target wasm examples/cmd/main
```

示例零网络，真读写走本机磁盘。继续在仓库根目录运行 CI 同款模块清单与 README 检查
（需要 Bash、Python，且 `MOON_HOME` 指向已安装的 MoonBit 工具链）：

```bash
bash scripts/module-manifest-check.sh
bash scripts/readme-check.sh
```

`readme-check.sh` 抽的是各 README「最小用法」里的那些块，连块里的 `import { … }` 一起抽——
文档写的 import 与 `moon add` 清单就是被判的那一份，不是门禁自己在别处备的一份。

## 怎么确定性地跑

哪一档不需要凭据、哪一档要哪几个 env、跑完该看到什么，逐条写在这里。免凭据那一档在任一台装好
工具链的机器上都应该给出同一读数。

**免凭据档**（仓库根目录，不带任何 env）：

```bash
moon test --target wasm -j 1 --no-render
moon test --target native -j 1 --no-render
```

两档各打印一行 `Total tests: N, passed: N, failed: 0`。N 不写在这份文档里，钉在
`.github/workflows/ci.yml` 的 `EXPECTED_TESTS` 上，与用例改动同笔更新。native 档还要一套这个平台
认得的 C 工具链：Windows 上要 MSVC（`cl.exe` 或 `clang-cl.exe`，MinGW 那套不被 native 后端接受，
缺时就报 `Windows native backend requires MSVC Build Tools`），Linux／macOS 用系统 `cc` 即可；
本机跑不动时，那一档的权威读数是 CI 里同一条命令的输出。

不带凭据时每条 live 腿各打一行 `SKIP IS NOT A PASS`。跳过几行是**算**出来的：CI 按"这条腿要的那批
env 本轮到不到位"逐条累加，多一行少一行都红。SKIP 不是绿灯，它只说明这一档要的真端点今天不在场。

两条本机容易踩的空读数：**你的 shell 里带着上面任何一族 env，全量 `moon test` 就真的打公网**，
网络抖一下就是 `cos network: timeout` 那样一条红——要确定性读数就先在干净 shell 里跑，或按下面的
包名逐腿跑。命令一律带 `--target`：不带时 `moon check`／`moon test` 读的是上一次建好的那一档，
会回一句 `NO work to do`，那不是读数。

**逐条腿单独跑**：`moon test --target wasm -j 1 --no-render <包>`。包名、它要什么、不给会怎样：

| 包 | 这一腿验的是 | 需要的 env |
|---|---|---|
| `verify/local_contract` | 本机磁盘那条腿跑完整份契约正文 | 无 |
| `verify/refuse_contract` | 能力位全 false 时每一族都在动手前拒 | 无 |
| `verify/facade` | 门面编排的失败档与复制/移动目标前缀行为 | 无 |
| `verify/s3_contract` | S3 与 S3 兼容端点 | `S3_LIVE_ENDPOINT` `S3_LIVE_BUCKET` `S3_LIVE_REGION` `S3_LIVE_AK` `S3_LIVE_SK`；canned ACL 那一档另读 `S3_ACL_ENDPOINT` `S3_ACL_AK` `S3_ACL_SK` |
| `verify/qiniu_contract` | 七牛 Kodo 原生协议 | `KODO_AK` `KODO_SK` `KODO_BUCKET`（可选 `KODO_DOMAIN`） |
| `verify/ftp_contract` | FTP（任一 vsftpd 实例） | `FTP_HOST` `FTP_USER` `FTP_PASS`（可选 `FTP_PORT` `FTP_DOMAIN`） |
| `verify/ftps_contract` | FTPS 显式 `AUTH TLS` | `FTPS_HOST` `FTPS_USER` `FTPS_PASS`（可选 `FTPS_PORT` `FTPS_DOMAIN` `FTPS_TRUST_PEM`） |
| `verify/oss_contract` | 阿里云 OSS | `OSS_AK` `OSS_SK` `OSS_BUCKET` `OSS_REGION`（可选 `OSS_DOMAIN`） |
| `verify/cos_contract` | 腾讯 COS | `COS_AK` `COS_SK` `COS_BUCKET` `COS_REGION`（可选 `COS_DOMAIN`） |
| `verify/obs_contract` | 华为 OBS | `OBS_AK` `OBS_SK` `OBS_BUCKET` `OBS_REGION`（可选 `OBS_DOMAIN`） |

可选域名项按各腿实际读取的名字给：`KODO_DOMAIN`／`FTP_DOMAIN`／`FTPS_DOMAIN` 会改写该腿使用的域名；
`COS_DOMAIN`／`OBS_DOMAIN` 用来跑自定义域名 + http 寻址档（未给时该档单独 SKIP）；`OSS_DOMAIN` 只做提示、不改寻址。
本轮前缀标签：S3 用 `MOONFS_RUN_TAG`，其余各腿用 `<家>_RUN_TAG`（如 `KODO_RUN_TAG`／`COS_RUN_TAG`／`OBS_RUN_TAG`／`OSS_RUN_TAG`／`FTP_RUN_TAG`／`FTPS_RUN_TAG`），
不给就用该腿兜底值；多轮并跑或复用同一只桶时靠它互不干扰。
OSS／COS／OBS 三家的真端点读数由各自仓的 CI 每轮提供，本仓这条 CI 刻意不带凭据。

**真端点从哪来**：本仓不给起服务端的脚本——被动端口段与 TLS 证书是服务端侧的事，脚本替你决定不了。
两条自备档的最低要求：`verify/s3_contract` 要一台 S3 兼容服务（任一台 MinIO，`S3_LIVE_ENDPOINT`
指过去；这一腿不建桶，`S3_LIVE_BUCKET` 所指那只要先存在）；`verify/ftp_contract`／
`verify/ftps_contract` 要一台开了被动端口段的 vsftpd，FTPS 那台还要配好证书，私有 CA 用
`FTPS_TRUST_PEM` 给 PEM 路径。七牛／OSS／COS／OBS 四档只能拿真账号跑。缺任何一项的读数都是同一句
`SKIP IS NOT A PASS`，不会蒙着跑也不会假装绿。

**示例**：`moon run --target wasm examples/cmd/main` 零网络、真读写本机临时目录，末尾几行是

```text
saved url=https://files.example.invalid/uploads/hello size=21
exists: true
download read=hello from the facade
get_file platform=local-1
deleted=true exists_now=false
example finished, workspace removed
```

## 新接一个平台

把 `mldong/moon-file-storage-verify` 引上，照本机那条腿的形状写一个测试包：造一个 `Fixture`
（你的 `Platform` ＋ 一个记录器 ＋ 一个前缀），调 `run_contract(fixture)`。这份正文覆盖对象族、
手动分片五步、预签名、同平台复制与移动、列举、ACL、用户元数据；声称没有的那一族，被问到必须拿到
`NotSupported`。跑不过就别进发布清单。

## 验收口径

- 每个后端跑同一份契约，`false` 档也要真断：声称没有某一族，被问到就必须 `NotSupported`，
  不能应下来却什么也不做。
- 能力位说的是这套存储有没有这一族，不是这一次调用会不会成功；各家兼容端点的差别由接入方声明。
- 记不上账不撤回已写好的对象：账没落地是看得见的失败，悄悄删对象是不可见的丢数据。
- 记录器并发：`FileRecorder` 对同一 `root_dir` 的任务/实例/进程加锁串行，写入走临时文件原子替换；
  同一会话并发分片、多后端同号会话与并发对象读写由测试覆盖。
- 本机验收全在 wasm 档；native 只 `moon check`，运行证据交流水线（Windows 上 native 构建需要
  MSVC Build Tools，缺了属环境缺件，不是代码问题）。
- CI 里没有凭据的那几条腿会打 `SKIP IS NOT A PASS` 并照样过关——**CI 的绿覆盖的是单元档与发布物
  形状，不是真端点**。真端点要在带凭据的环境里按同一份正文另跑一次。
- 上面这段 `moonbit` 由 `scripts/readme-check.sh` 抽进独立工程真编译真跑，跑不过就是门禁红。

## 状态

走 mooncakes 发布的是门面 `mldong/moon-file-storage`、各件平台适配、文件记录器 `-recorder-file`
与契约套件 `-verify`——**具体哪几件、各到哪一代，一律现读**：清单住在 `.github/workflows/ci.yml`
的 publish job（拓扑序：门面先，`-verify` 最后），而那份清单与磁盘上的模块目录由
`scripts/module-manifest-check.sh` 逐项对照（上一轮抓到过两处手抄漏项，判据因此不再靠人记）。
`examples` 不发；曾推迟过的 `platform-obs` 已在 2026-10-21 随 `mldong/moon-obs@0.1.0` 上注册表后
补进清单，那张推迟表现在是空的——脚本对"目录已进 publish 清单却还挂在推迟表上"也会红，
所以撤除推迟那一档不会漏。注册表页面，或 `moon add <模块>` 之后 `moon.mod` 回写的那一行，
才是用户真装得到的那一份，本文件不写死版本号。

公共 API 一旦发布就是冻结对象（`Platform` 与 `Recorder` 的方法签名、`Capabilities` 的七个能力位）：
改形状要前进代次，而且**连注释都要重发才上注册表页面**（发布包根就是模块目录，页面读的是那份 README）。
FTP 那件的接入判据已满足（上游 0.2.5 修复、硬钉开关摘除、契约腿复跑绿，2026-11-01 起上注册表）；
FTPS 的 `tls`／`trust_pem_file` 两开关同批进 `moon-file-storage-ftp`。已发布的东西不会自己变，
装得到的代次以注册表页面为准。

## 许可

Apache-2.0。机制与概念层面参考
[x-file-storage](https://github.com/dromara/x-file-storage)（Java 生态统一文件存储框架，
同 Apache-2.0）；代码全部原创，未移植源码。
