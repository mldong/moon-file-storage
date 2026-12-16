# mldong/moon-file-storage-recorder-file

把上传记录落成本机 JSON Lines：一行一条对象记录，分片子记录另存一张。换后端不改这一层，
想换存法（数据库、云端表）也只换这一层——它实现的是 `Recorder` 端口。分片记录以
`(platform, upload_id, part_number)` 为键、按 `(platform, upload_id)` 清理，不同后端即使返回
相同的会话号或分片号也不会互相覆盖、误删。

## 最小用法

```moonbit
import {
  "mldong/moon-file-storage/model",
  "mldong/moon-file-storage-recorder-file/file" @record,
  "moonbitlang/async",
  "moonbitlang/async/fs",
}
```

```moonbit
async test "记录写得进读得出，按后端与会话号清理子记录" {
  let root = @fs.tmpdir(prefix="moonfs-readme-record") catch {
    err => fail("tmpdir: " + err.to_string())
  }
  let _ = @fs.mkdir(root, recursive=true, allow_exist=true) catch {
    err => fail("mkdir: " + err.to_string())
  }
  let recorder = @record.FileRecorder::new(@record.FileRecorderConfig::{
    root_dir: root,
  })
  let intent = @model.FileInfo::draft("local-9", "uploads", "note", "txt")
  let info = intent.stamped(@model.Stamp::{
    platform: None,
    path: Some("uploads/note.txt"),
    url: Some("https://files.example.invalid/uploads/note.txt"),
    size: Some(7L),
    create_time: Some(1760000000000L),
    upload_id: None,
    upload_status: None,
    user_metadata: None,
  })
  let first = recorder.save(info) catch {
    _ => fail("save raised")
  }
  assert_true(first)
  // 同一个 URL 再存一次不改写已有行——判"这条记录还在不在"要用另一次读取。
  let again = recorder.save(info) catch {
    _ => fail("second save raised")
  }
  assert_true(!again)
  let row = recorder.get_by_url(info.url) catch {
    _ => fail("get_by_url raised")
  }
  match row {
    Some(found) => assert_eq(found.size, Some(7L))
    None => fail("the row written above is not readable back")
  }
  let _ = recorder.save_file_part(@model.FilePartInfo::{
    platform: "local-9",
    upload_id: "up-1",
    part_number: 1,
    size: 4096L,
    etag: "\"e\"",
  }) catch {
    _ => fail("save_file_part raised")
  }
  let parts = recorder.part_rows() catch {
    _ => fail("part_rows raised")
  }
  assert_eq(parts.length(), 1)
  let _ = recorder.delete_file_part_by_upload_id("local-9", "up-1") catch {
    _ => fail("delete_file_part_by_upload_id raised")
  }
  let cleared = recorder.delete(info.url) catch {
    _ => fail("delete raised")
  }
  assert_true(cleared)
  let _ = @fs.rmdir(root, recursive=true) catch {
    err => println("cleanup raised " + err.to_string())
  }
}
```

`part_rows` 是这个实现自带的读回入口，不属于端口：端口只承诺写与清，读回是本机文件才可做的
事。验收要求就是"另起一个实例读回并数盘上的行"，而不是相信写调用没抛就是写进去了。

## 并发口径

同一 `root_dir` 上的每次读写先取进程内 gate，再对根目录下 `.moonfs-recorder.lock` 取独占
advisory 锁；任务、实例与进程之间按单写者串行化，读改写不会丢行。写入先落到
`<账本>.tmp` 再原子 rename 替换，另一侧不会读到半截 JSON Lines。锁文件是隐藏实现细节，
不计入账本行数；绕过记录器直接手改这两份 JSONL 不受这把锁保护。

## 装法

```bash
moon add mldong/moon-file-storage
moon add mldong/moon-file-storage-recorder-file
moon add moonbitlang/async@0.22.7
```

上面 import 块里每一条都要有对应的一发 `moon add`：MoonBit 的传递依赖不会自动可见，少一条就报
"containing module is not imported"。代次现读各模块 `moon.mod` 的 `version`。工具链：moonc 0.10.22 或更新（本仓用到 `radix=` 命名参数；CI 每轮装 latest）。

`import` 块写在你放代码那个包的 `moon.pkg` 里：别名在主文件里用就写普通 `import { … }`，只在
`*_test.mbt`（黑盒测试）里用则要写 `import { … } for "test"`，否则会报 unused_package 警告。

## 源码与反馈

这一件的源码、契约腿读数与 issue 入口都在
[`mldong/moon-file-storage`](https://github.com/mldong/moon-file-storage)。

## 许可

Apache-2.0。
