# mldong/moon-file-storage-obs

华为云 OBS 的存储端口适配：把 `mldong/moon-obs` 的原生 XML API 客户端（V4＝
`AWS4-HMAC-SHA256` 签名、虚主机寻址、`?uploads` 分片链、`X-Amz-*` 预签名参数）接到
`FileStorage` 端口上，业务代码只面对 `FileInfo`、上传来源与错误分档，不需要知道头名前缀、
`acl=` 空值参数与 `AccessControlPolicy`。

## 最小用法

```moonbit
import {
  "mldong/moon-file-storage/model",
  "mldong/moon-file-storage-obs/obs",
  "mldong/moon-hutool/http" @transport,
  "mldong/moon-obs/auth" @obsauth,
  "mldong/moon-obs/config" @obsconfig,
  "mldong/moon-obs/obs" @obssdk,
  "moonbitlang/async",
}
```

```moonbit
async test "能力位里 acl 是真的；预签名是本地算出来的，一条请求都不发" {
  let transport : &@transport.Transport = @transport.AsyncHttpTransport::new()
  let client = @obssdk.Client::new(
    @obsconfig.Config::new(
      "obs.cn-north-4.myhuaweicloud.com",
      "cn-north-4",
      @obsauth.Credentials::new("ak", "sk"),
    ),
    transport,
  )
  let domain = "https://examplebucket.obs.cn-north-4.myhuaweicloud.com"
  let platform = @obs.ObsPlatform::new(@obs.ObsPlatformConfig::{
    platform: "obs",
    bucket: "examplebucket",
    domain: Some(domain),
    client,
  })
  let caps = platform.capabilities()
  assert_true(caps.multipart_upload)
  assert_true(caps.presigned_url)
  assert_true(caps.metadata)
  // 与阿里云那一格正相反：写 `public-read` 被收下、匿名 GET 真取回字节（可逆），这是真桶读数
  assert_true(caps.acl)
  let intent = @model.FileInfo::draft("obs", "", "note", "txt")
  let info = intent.stamped(@model.Stamp::{
    platform: None,
    path: Some("2026/10/note.txt"),
    url: Some(domain + "/2026/10/note.txt"),
    size: None,
    create_time: None,
    upload_id: None,
    upload_status: None,
    user_metadata: None,
  })
  let url = platform.presigned_url(info, @model.PresignMethod::Get, 120) catch {
    _ => fail("presigned_url raised on a storage that claims the family")
  }
  assert_true(url.has_prefix(domain))
  assert_true(url.find("X-Amz-Algorithm=AWS4-HMAC-SHA256") is Some(_))
  assert_true(url.find("X-Amz-Expires=120") is Some(_))
  assert_true(url.find("2026/10/note.txt") is Some(_))
}

///|
async test "没给 domain 就在发出请求之前拒；私有桶的地址不该被编成一条能打开的链接" {
  let transport : &@transport.Transport = @transport.AsyncHttpTransport::new()
  let client = @obssdk.Client::new(
    @obsconfig.Config::new(
      "obs.cn-north-4.myhuaweicloud.com",
      "cn-north-4",
      @obsauth.Credentials::new("ak", "sk"),
    ),
    transport,
  )
  let platform = @obs.ObsPlatform::new(@obs.ObsPlatformConfig::{
    platform: "obs",
    bucket: "examplebucket",
    domain: None,
    client,
  })
  let refused = try {
    let _ = platform.get_file("https://examplebucket.obs.cn-north-4.myhuaweicloud.com/2026/10/note.txt")
    "no-error"
  } catch {
    @model.StorageError::InvalidInput(reason) => "InvalidInput:" + reason
    _ => "other"
  }
  assert_true(refused.has_prefix("InvalidInput:"))
}
```

`get_file` 那一发是**故意**选的第二档：它在建 URL／反解 key 的那一步就要 `domain`，
所以拒发生在发出任何请求之前。`presigned_url` 反而不读 `domain`——它拼的是 SDK 自家
虚主机串，两处不一致时"预签名 URL 以 domain 开头"这一档会红，上面第一档把它钉住了。

## 装法

```bash
moon add mldong/moon-file-storage
moon add mldong/moon-file-storage-obs
moon add mldong/moon-obs
moon add mldong/moon-hutool
moon add moonbitlang/async@0.22.7
```

上面 import 块里每一条都要有对应的一发 `moon add`：MoonBit 的传递依赖不会自动可见，少一条就报
"containing module is not imported"。代次现读各模块 `moon.mod` 的 `version`。工具链：moonc 0.10.22 或更新（本仓用到 `radix=` 命名参数；CI 每轮装 latest）。

`import` 块写在你放代码那个包的 `moon.pkg` 里：别名在主文件里用就写普通 `import { … }`，只在
`*_test.mbt`（黑盒测试）里用则要写 `import { … } for "test"`，否则会报 unused_package 警告。

`mldong/moon-obs` 已在注册表上，本模块的 `moon.mod` 就直接钉它那一代。开发期曾经靠根
`moon.work` 把未发布的隔壁仓挂成 member（`moon.mod` 的 `import` 只收"注册表＋版本"
这一种依赖），发版后那条已撤。

## 用之前要知道的几件事

- **只有 virtual-hosted 寻址**：path 风格的对象请求一律 403 `VirtualHostDomainRequired`
  （真桶实测），所以配置面没有"寻址风格"开关，SDK 的 `path_style_url` 本身永远响亮拒绝。
- `domain` 可以是 SDK 派生的虚主机前缀（`https://<bucket>.obs.<region>.myhuaweicloud.com`），也可以是
  桶侧已绑定的自定义域名：SDK 的 `Config::with_domain` 支持自定义 host（寻址档实测用 `http://`，
  因为测试桶 443 证书没绑该域名），配置里的 host 与 `domain` 保持一致时预签名串也绑同一 `Host`。
  没给 `domain` 就在发出任何请求之前拒。
- **canned ACL 报 true**：`public-read` 生效后匿名 GET 200、改回 `private` 又 403，可逆；
  原生面允许匿名请求（`403 AccessDenied` 是 ACL 的答案，不是兼容面那种
  `400 NotSupportAnonymous`），所以公开读 URL 在原生面是真能打开的。`private`／
  `public-read`／`public-read-write` 三档都被收（与 COS 拒对象级 `public-read-write`
  相反）；坏取值回 400 `InvalidArgument`，原样透出，不在本地猜档位。
- 判"对象不存在"只看 HTTP 状态码 404：`HEAD /<key>` 打不存在的键只有状态码、没有 XML
  正文，此时协议层的 `code` 是空串。abort 之后再查 `list_parts` 回 404 `NoSuchUpload`，
  同落 `NotFound`，不折叠成"空的一页"。
- 列举走 V1（`marker`／`NextMarker`）。原生面也收 `list-type=2`（回体带 `KeyCount`／
  `NextContinuationToken`、无 `Marker`），但 SDK 的承诺面只有 V1——没有参照实现的行为
  不实现，这一腿不把它写进保证。
- 用户元数据两侧同一坐标系：写 `metadata~` 时键名**不带**头前缀，`stat` 读回来的也是
  剥掉前缀的那批（V4 在原生端点的真桶头名前缀是 `x-amz-*`，那一族的选择归 SDK 一处）。
- 预签名有效期 **1..604800 秒**（永久密钥七天）在 SDK 本地把关，越界就地
  `InvalidInput`——与 COS 的"没有文档数字"相反；`Host` 必入签
  （`X-Amz-SignedHeaders=host`）。PUT 那一档不锁 Content-Type。
- 分片下限 **100KiB**（真桶实测 100KiB 过、99KiB/50KiB 回 400 `EntityTooSmall`）；
  存储契约的默认分片 5MiB 安全，这条腿不需要为契约改任何参数。分片号越界
  （`1..10000` 之外）**在发出请求之前**拒——这一格由 SDK 本地校验，落 `InvalidInput`。
- 签名 scope 里的区域**不被端点比对**（签错区域仍 200，真桶实测）：不要拿签名当"区域
  对不对"的校验手段；域名里的区域填错会从路由侧回 404 `NoSuchBucket`，两件事不是一回事。

## 源码与反馈

这一件的源码、契约腿读数与 issue 入口都在
[`mldong/moon-file-storage`](https://github.com/mldong/moon-file-storage)；OBS 原生协议客户端另在
[`mldong/moon-obs`](https://github.com/mldong/moon-obs)。

## 许可

Apache-2.0。
