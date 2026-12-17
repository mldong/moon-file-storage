# mldong/moon-file-storage-local

本机磁盘后端：把对象存到指定根目录下，URL 由配置的域名拼出来。参考件对它也是真实现——
手动分片与同平台复制、移动都做得动，只有预签名不做。

## 最小用法

```moonbit
import {
  "mldong/moon-file-storage/model",
  "mldong/moon-file-storage/storage",
  "mldong/moon-file-storage-local/local",
  "mldong/moon-file-storage-recorder-file/file" @record,
  "moonbitlang/async",
  "moonbitlang/async/fs",
  "moonbitlang/core/encoding/utf8",
}
```

```moonbit
async test "写进去的文件就在盘上，删掉之后只剩空目录" {
  let root = @fs.tmpdir(prefix="moonfs-readme-local") catch {
    err => fail("tmpdir: " + err.to_string())
  }
  let _ = @fs.mkdir(root, recursive=true, allow_exist=true) catch {
    err => fail("mkdir: " + err.to_string())
  }
  let platform = @local.LocalPlatform::new(@local.LocalConfig::{
    platform: "local-2",
    root_dir: root,
    domain: "https://disk.example.invalid",
    base_path: "data",
  })
  let recorder = @record.FileRecorder::new(@record.FileRecorderConfig::{
    root_dir: root + "/records",
  })
  let service = @storage.Service::new([platform], recorder)
  let intent = @model.FileInfo::draft("local-2", "data", "note.txt", "txt")
  let saved = service.save(
    intent,
    @model.UploadSource::Bytes(@utf8.encode("on disk")),
  )
  assert_eq(saved.url, "https://disk.example.invalid/data/note.txt")
  let names = @fs.readdir(root + "/data") catch {
    err => fail("readdir: " + err.to_string())
  }
  assert_true(names.length() > 0)
  // 列举是单层的：分片子记录住的目录也算目录里的一项，递归不在这族的承诺里。
  let page = service.list_files("local-2", "data", "", None) catch {
    _ => fail("list_files raised on the local leg")
  }
  assert_true(page is Some(_))
  let removed = service.delete(saved)
  assert_true(removed)
  let _ = @fs.rmdir(root, recursive=true) catch {
    err => println("cleanup raised " + err.to_string())
  }
}
```

`upload_source` 的三种形状里 `Path` 走的是本机路径的直传，适合"文件已经在机器上"的场景；
`Stream` 边读边写，不先把整份读进内存。

保存与分片合并都先写同目录临时文件（`.moonfs-tmp-*`，`list_files` 自动过滤）再原子 rename：并发保存同一键时读侧只会看到完整的旧对象
或完整的新对象，不会读到写了一半的内容；失败写入会清理临时文件；并发删除同一对象是幂等的，并发完成同一分片会话会串行且重复完成返回已合并对象。

## 装法

```bash
moon add mldong/moon-file-storage
moon add mldong/moon-file-storage-local
moon add mldong/moon-file-storage-recorder-file
moon add moonbitlang/async@0.22.7
```

上面 import 块里每一条都要有对应的一发 `moon add`：MoonBit 的传递依赖不会自动可见，少一条就报
"containing module is not imported"。`moonbitlang/core/*`（如 `encoding/utf8`）属标准库，随工具链
在场，不用单独装。代次现读各模块 `moon.mod` 的 `version`。工具链：moonc 0.10.22 或更新（本仓用到 `radix=` 命名参数；CI 每轮装 latest）。

`import` 块写在你放代码那个包的 `moon.pkg` 里：别名在主文件里用就写普通 `import { … }`，只在
`*_test.mbt`（黑盒测试）里用则要写 `import { … } for "test"`，否则会报 unused_package 警告。

## 源码与反馈

这一件的源码、契约腿读数与 issue 入口都在
[`mldong/moon-file-storage`](https://github.com/mldong/moon-file-storage)。

## 许可

Apache-2.0。
