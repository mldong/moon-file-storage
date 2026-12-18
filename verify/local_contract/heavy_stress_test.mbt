///|
/// 重负载压测组（2026-12-18 起）：把本机平台 + 文件记录器的并发规模从几十路上推
/// 到 64–128 路、轮数翻倍，判据仍是可验证事实：零错误、账本与盘面成对、
/// 合并结果按号有序、临时件不留残余。耗时只打印、不设闸（CI 机器快慢不一，
/// 断言必须与时间无关）。复用本包 `local_stress_test.mbt` 里的 helper。

///|
fn heavy_big_unit(ch : Char, count : Int32) -> String {
  let unit = StringBuilder()
  for _ in 0..<count {
    unit.write_char(ch)
  }
  unit.to_string()
}

///|
/// 数一下目录里还剩多少 `.moonfs-tmp-*` 临时件（含分片 staging）。
async fn heavy_temp_leftover(dir : String) -> Int32 {
  let mut total = 0
  let entries = @fs.readdir(dir) catch {
    error => fail("readdir " + dir + ": " + error.to_string())
  }
  for name in entries {
    let path = dir + "/" + name
    let kind = @fs.kind(path) catch {
      error => fail("stat " + path + ": " + error.to_string())
    }
    if kind == @fs.FileKind::Directory {
      total = total + heavy_temp_leftover(path)
    } else if name.contains(".moonfs-tmp-") {
      total = total + 1
    }
  }
  total
}

///|
async test "HEAVY1 128 路×3 轮 save/读回/delete 全量对账" {
  let root = stress_root()
  let platform = @local.LocalPlatform::new(@local.LocalConfig::{
    platform: "local-1",
    root_dir: root,
    domain: "https://local.stress.invalid",
    base_path: "uploads",
  })
  let recorder = @record.FileRecorder::new(@record.FileRecorderConfig::{
    root_dir: root + "/records",
  })
  let service = @storage.Service::new([platform], recorder)
  let errors : Array[String] = []
  let started = @date.now_millis()
  for round in 0..<3 {
    let saved : Array[@model.FileInfo] = []
    @async.with_task_group() <| group => {
      for i in 0..<128 {
        let n = i
        let r = round
        group.spawn_bg() <| () => {
          let name = "h-" + r.to_string() + "-" + n.to_string() + ".txt"
          let body = "payload-" + name
          let intent = @model.FileInfo::draft("local-1", "uploads", name, "txt")
          try {
            let info = service.save(
              intent,
              @model.UploadSource::Bytes(@utf8.encode(body)),
            )
            saved.push(info)
          } catch {
            error => errors.push("save " + name + ": " + stress_error(error))
          }
        }
      }
    }
    assert_eq(errors, [])
    assert_eq(saved.length(), 128)
    let rows = recorder.record_rows() catch {
      error => fail("record_rows: " + stress_error(error))
    }
    assert_true(rows.length() >= 128)
    for info in saved {
      let path = root + "/uploads/" + info.filename
      let data = @fs.read_file(path) catch {
        error => fail("read " + path + ": " + error.to_string())
      }
      let text = @utf8.decode_lossy(data.binary())
      assert_true(text.has_prefix("payload-"))
      assert_true(text.contains(info.filename))
    }
    let deleted : Array[Bool] = []
    @async.with_task_group() <| group => {
      for info in saved {
        let target = info
        group.spawn_bg() <| () => {
          deleted.push(service.delete(target)) catch {
            error =>
              errors.push(
                "delete " + target.filename + ": " + stress_error(error),
              )
          }
        }
      }
    }
    assert_eq(errors, [])
    assert_eq(deleted.length(), 128)
    assert_eq(deleted.filter(ok => ok).length(), 128)
    let left = stress_files_under(root + "/uploads")
    let after = recorder.record_rows() catch {
      error => fail("record_rows after: " + stress_error(error))
    }
    assert_eq(left, 0)
    assert_eq(after.length(), 0)
  }
  let elapsed = @date.now_millis() - started
  println("HEAVY1 128×3 轮 save/delete 耗时 ms=" + elapsed.to_string())
  assert_eq(heavy_temp_leftover(root), 0)
  let _ = @fs.rmdir(root, recursive=true) catch { _ => () }
}

///|
async test "HEAVY2 同键 64 路并发大对象 save：读到的内容不撕裂、账本大小跟盘面一致" {
  let root = stress_root()
  let platform = @local.LocalPlatform::new(@local.LocalConfig::{
    platform: "local-1",
    root_dir: root,
    domain: "https://local.stress.invalid",
    base_path: "uploads",
  })
  let recorder = @record.FileRecorder::new(@record.FileRecorderConfig::{
    root_dir: root + "/records",
  })
  let service = @storage.Service::new([platform], recorder)
  let path = root + "/uploads/heavy-same.txt"
  let errors : Array[String] = []
  let torn : Array[Int32] = []
  // 256 KiB 一段，两种内容，读回必须整段是 A 或整段是 B
  let body_a = heavy_big_unit('a', 262144)
  let body_b = heavy_big_unit('b', 262144)
  let started = @date.now_millis()
  @async.with_task_group() <| group => {
    for i in 0..<64 {
      let n = i
      group.spawn_bg() <| () => {
        let body = if n % 2 == 0 { body_a } else { body_b }
        let intent = @model.FileInfo::draft(
          "local-1", "uploads", "heavy-same.txt", "txt",
        )
        let _ = service.save(
          intent,
          @model.UploadSource::Bytes(@utf8.encode(body)),
        ) catch {
          error => {
            errors.push(stress_error(error))
            abort("save failed")
          }
        }
      }
    }
    for _ in 0..<16 {
      group.spawn_bg() <| () => {
        for _ in 0..<20 {
          let maybe = Some(@fs.read_file(path)) catch { _ => None }
          match maybe {
            None => ()
            Some(data) => {
              let got = @utf8.decode_lossy(data.binary())
              if got.length() > 0 && got != body_a && got != body_b {
                torn.push(got.length())
              }
            }
          }
        }
      }
    }
  }
  let elapsed = @date.now_millis() - started
  println("HEAVY2 同键 64 路 256KiB save 耗时 ms=" + elapsed.to_string())
  assert_eq(errors, [])
  assert_eq(torn, [])
  // 账本大小与盘面逐字一致
  let data = @fs.read_file(path) catch {
    error => fail("read final: " + error.to_string())
  }
  let disk_size = data.binary().length().to_int64()
  let row = recorder.get_by_url(
    "https://local.stress.invalid/uploads/heavy-same.txt",
  ) catch {
    error => fail("get_by_url: " + stress_error(error))
  }
  match row {
    Some(record) => assert_eq(record.size, Some(disk_size))
    None => fail("ledger row missing for heavy-same.txt")
  }
  assert_eq(heavy_temp_leftover(root), 0)
  let _ = @fs.rmdir(root, recursive=true) catch { _ => () }
}

///|
async test "HEAVY3 64 路并发分片上传 48 片：合并按号有序、分片账清零" {
  let root = stress_root()
  let platform = @local.LocalPlatform::new(@local.LocalConfig::{
    platform: "local-1",
    root_dir: root,
    domain: "https://local.stress.invalid",
    base_path: "uploads",
  })
  let recorder = @record.FileRecorder::new(@record.FileRecorderConfig::{
    root_dir: root + "/records",
  })
  let service = @storage.Service::new([platform], recorder)
  let draft = @model.FileInfo::draft(
    "local-1", "uploads", "heavy-mp.bin", "bin",
  )
  let staged = service.init_multipart(draft) catch {
    error => fail("init_multipart: " + stress_error(error))
  }
  let errors : Array[String] = []
  let started = @date.now_millis()
  @async.with_task_group() <| group => {
    for i in 0..<48 {
      let number = i + 1
      group.spawn_bg() <| () => {
        let text = number.to_string() + ":abcdefghij;"
        try
          service.upload_part(
            staged,
            number,
            @model.UploadSource::Bytes(@utf8.encode(text)),
          )
          |> ignore
        catch {
          error => errors.push(stress_error(error))
        }
      }
    }
  }
  assert_eq(errors, [])
  let listed = service.list_parts(staged, 0) catch {
    error => fail("list_parts: " + stress_error(error))
  }
  assert_eq(listed.parts.length(), 48)
  let done = service.complete_multipart(staged, None) catch {
    error => fail("complete: " + stress_error(error))
  }
  let sink = @fs.create(root + "/heavy-merged.bin", allow_existing=true) catch {
    error => fail("create: " + error.to_string())
  }
  service.download(done, sink) catch {
    error => fail("download: " + stress_error(error))
  }
  sink.close()
  let out = @fs.read_file(root + "/heavy-merged.bin") catch {
    error => fail("read: " + error.to_string())
  }
  let got = @utf8.decode_lossy(out.binary())
  let expected = StringBuilder()
  for i in 1..<49 {
    expected.write_string(i.to_string() + ":abcdefghij;")
  }
  let parts_after = recorder.part_rows() catch {
    error => fail("part_rows: " + stress_error(error))
  }
  let elapsed = @date.now_millis() - started
  println("HEAVY3 64 路×48 片分片合并耗时 ms=" + elapsed.to_string())
  assert_eq(got, expected.to_string())
  assert_eq(parts_after.length(), 0)
  assert_eq(heavy_temp_leftover(root), 0)
  let _ = @fs.rmdir(root, recursive=true) catch { _ => () }
}

///|
async test "HEAVY4 同键 delete/save 竞争 120 轮：对象与账本始终成对" {
  let root = stress_root()
  let platform = @local.LocalPlatform::new(@local.LocalConfig::{
    platform: "local-1",
    root_dir: root,
    domain: "https://local.stress.invalid",
    base_path: "uploads",
  })
  let recorder = @record.FileRecorder::new(@record.FileRecorderConfig::{
    root_dir: root + "/records",
  })
  let service = @storage.Service::new([platform], recorder)
  let errors : Array[String] = []
  let mismatches : Array[String] = []
  let started = @date.now_millis()
  for round in 0..<120 {
    let name = "pair-" + round.to_string() + ".txt"
    let intent = @model.FileInfo::draft("local-1", "uploads", name, "txt")
    let first = service.save(
      intent,
      @model.UploadSource::Bytes(@utf8.encode("old")),
    ) catch {
      error => fail("seed save: " + stress_error(error))
    }
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => {
        try service.delete(first) |> ignore catch {
          error => errors.push("delete: " + stress_error(error))
        }
      }
      group.spawn_bg() <| () => {
        try
          service.save(intent, @model.UploadSource::Bytes(@utf8.encode("new")))
          |> ignore
        catch {
          error => errors.push("save: " + stress_error(error))
        }
      }
    }
    let row = recorder.get_by_url(first.url) catch {
      error => fail("get_by_url: " + stress_error(error))
    }
    let exists = @fs.exists(root + "/uploads/" + name) catch {
      error => fail("exists: " + error.to_string())
    }
    match (row, exists) {
      (Some(_), true) => ()
      (None, false) => ()
      _ => mismatches.push(name)
    }
  }
  let elapsed = @date.now_millis() - started
  println("HEAVY4 delete/save 竞争 120 轮耗时 ms=" + elapsed.to_string())
  assert_eq(errors, [])
  assert_eq(mismatches, [])
  assert_eq(heavy_temp_leftover(root), 0)
  let _ = @fs.rmdir(root, recursive=true) catch { _ => () }
}

///|
async test "HEAVY5 48 路并发 copy + move 同一源：只允许 NotFound 类竞争错误、成功目标内容正确、账本与盘面成对" {
  let root = stress_root()
  let platform = @local.LocalPlatform::new(@local.LocalConfig::{
    platform: "local-1",
    root_dir: root,
    domain: "https://local.stress.invalid",
    base_path: "uploads",
  })
  let recorder = @record.FileRecorder::new(@record.FileRecorderConfig::{
    root_dir: root + "/records",
  })
  let service = @storage.Service::new([platform], recorder)
  let src = service.save(
    @model.FileInfo::draft("local-1", "uploads", "src.bin", "bin"),
    @model.UploadSource::Bytes(@utf8.encode("copy-me")),
  ) catch {
    error => fail("seed save: " + stress_error(error))
  }
  // 同一源被 24 路 copy + 24 路 move 同时取用：允许的失败只有 NotFound（源被并发
  // move/delete 拿走），其余错误类一律算缺陷；成功的目标必须内容正确、账本与盘面成对。
  let errors : Array[String] = []
  let ok_copies : Array[String] = []
  let ok_moves : Array[String] = []
  let started = @date.now_millis()
  @async.with_task_group() <| group => {
    for i in 0..<24 {
      let n = i
      group.spawn_bg() <| () => {
        let dest = @model.FileInfo::draft(
          "local-1",
          "uploads",
          "c-" + n.to_string() + ".bin",
          "bin",
        )
        try {
          service.copy(src, dest) |> ignore
          ok_copies.push("c-" + n.to_string() + ".bin")
        } catch {
          @model.StorageError::NotFound(_) => ()
          error => errors.push("copy: " + stress_error(error))
        }
      }
    }
    for i in 0..<24 {
      let n = i
      group.spawn_bg() <| () => {
        let dest = @model.FileInfo::draft(
          "local-1",
          "uploads",
          "m-" + n.to_string() + ".bin",
          "bin",
        )
        try {
          service.move_file(src, dest) |> ignore
          ok_moves.push("m-" + n.to_string() + ".bin")
        } catch {
          @model.StorageError::NotFound(_) => ()
          error => errors.push("move: " + stress_error(error))
        }
      }
    }
  }
  let elapsed = @date.now_millis() - started
  println(
    "HEAVY5 48 路 copy+move 同一源耗时 ms=" +
    elapsed.to_string() +
    " ok_copy=" +
    ok_copies.length().to_string() +
    " ok_move=" +
    ok_moves.length().to_string(),
  )
  assert_eq(errors, [])
  // 最多一路 move 能拿到源；只要成功过，目标内容必须逐字正确
  if ok_moves.length() > 1 {
    println("DIAG multi-move success: " + ok_moves.join(","))
    let names = @fs.readdir(root + "/uploads") catch {
      error => fail("readdir: " + error.to_string())
    }
    println("DIAG disk files: " + names.join(", "))
    let src_still = @fs.exists(root + "/uploads/src.bin") catch { _ => false }
    println("DIAG src.bin still present: " + src_still.to_string())
  }
  assert_true(ok_moves.length() <= 1)
  for name in ok_copies {
    let path = root + "/uploads/" + name
    let data = @fs.read_file(path) catch {
      error => fail("read " + path + ": " + error.to_string())
    }
    assert_eq(@utf8.decode_lossy(data.binary()), "copy-me")
  }
  for name in ok_moves {
    let path = root + "/uploads/" + name
    let data = @fs.read_file(path) catch {
      error => fail("read " + path + ": " + error.to_string())
    }
    assert_eq(@utf8.decode_lossy(data.binary()), "copy-me")
  }
  // 账本行与盘面成对：每行都对应一个真实文件。
  // 有 move 成功时源文件与源账本行被 move 消费掉（rename 走人 + 清账），
  // 没 move 成功时源仍在。公式要按这两种终态各算。
  let rows = recorder.record_rows() catch {
    error => fail("record_rows: " + stress_error(error))
  }
  let src_still = ok_moves.length() == 0
  let consumed = if src_still { 0 } else { 1 }
  let expected = 1 + ok_copies.length() + ok_moves.length() - consumed
  let files = stress_files_under(root + "/uploads")
  if rows.length() != expected || files != expected {
    let names = @fs.readdir(root + "/uploads") catch {
      error => fail("readdir: " + error.to_string())
    }
    println("DIAG disk files: " + names.join(", "))
    let urls : Array[String] = []
    for row in rows {
      urls.push(row.url)
    }
    println("DIAG ledger rows: " + urls.join(", "))
  }
  assert_eq(rows.length(), expected)
  assert_eq(files, expected)
  assert_eq(heavy_temp_leftover(root), 0)
  let _ = @fs.rmdir(root, recursive=true) catch { _ => () }
}
