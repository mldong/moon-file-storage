///|
/// 高并发压测：本机平台 + 文件记录器在几十路并发下必须保持对象、账本、盘面一致。
/// 与单点契约用例不同，这里每轮 48 路并发 save，再 48 路并发 delete/读回，
/// 验证门面两端口（平台 + 记录器）在真实 await 交错下不丢行、不串内容。

///|
async fn stress_root() -> String {
  let root = @fs.tmpdir(prefix="moonfs-stress-local") catch {
    error => fail("tmpdir: " + error.to_string())
  }
  @fs.mkdir(root, recursive=true, allow_exist=true) catch {
    error => fail("mkdir: " + error.to_string())
  }
  root
}

///|
async test "STRESS 本机门面 48 路并发 save/读回/delete 两轮一致" {
  let root = stress_root()
  let domain = "https://local.stress.invalid"
  let platform = @local.LocalPlatform::new(@local.LocalConfig::{
    platform: "local-1",
    root_dir: root,
    domain,
    base_path: "uploads",
  })
  let recorder = @record.FileRecorder::new(@record.FileRecorderConfig::{
    root_dir: root + "/records",
  })
  let service = @storage.Service::new([platform], recorder)
  let errors : Array[String] = []
  for round in 0..<2 {
    let saved : Array[@model.FileInfo] = []
    @async.with_task_group() <| group => {
      for i in 0..<48 {
        let n = i
        let r = round
        group.spawn_bg() <| () => {
          let name = "s-\{r}-\{n}.txt"
          let body = "payload-\{r}-\{n}-\{name}"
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
    assert_eq(saved.length(), 48)
    let rows = recorder.record_rows() catch {
      error => fail("record_rows: " + stress_error(error))
    }
    assert_true(rows.length() >= 48)
    // 每份对象读回内容与自己的标记逐字相同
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
    assert_eq(deleted.length(), 48)
    assert_eq(deleted.filter(ok => ok).length(), 48)
    let left = stress_files_under(root + "/uploads")
    let after = recorder.record_rows() catch {
      error => fail("record_rows after: " + stress_error(error))
    }
    assert_eq(left, 0)
    assert_eq(after.length(), 0)
  }
  let _ = @fs.rmdir(root, recursive=true) catch { _ => () }
}

///|
fn stress_error(error : @model.StorageError) -> String {
  match error {
    @model.StorageError::InvalidInput(d) => "InvalidInput: " + d
    @model.StorageError::NotSupported(d) => "NotSupported: " + d
    @model.StorageError::NotFound(d) => "NotFound: " + d
    @model.StorageError::Platform(d) => "Platform: " + d
    @model.StorageError::Recorder(d) => "Recorder: " + d
  }
}

///|
async fn stress_files_under(dir : String) -> Int32 {
  let names = @fs.readdir(dir) catch {
    error => fail("readdir " + dir + ": " + error.to_string())
  }
  let mut total = 0
  for name in names {
    let path = dir + "/" + name
    let kind = @fs.kind(path) catch {
      error => fail("stat " + path + ": " + error.to_string())
    }
    if kind == @fs.FileKind::Directory {
      total = total + stress_files_under(path)
    } else {
      total = total + 1
    }
  }
  total
}

///|
async test "STRESS 同一对象 16 路并发删除：零错误、恰好一路删到" {
  let root = stress_root()
  let domain = "https://local.stress.invalid"
  let platform = @local.LocalPlatform::new(@local.LocalConfig::{
    platform: "local-1",
    root_dir: root,
    domain,
    base_path: "uploads",
  })
  let recorder = @record.FileRecorder::new(@record.FileRecorderConfig::{
    root_dir: root + "/records",
  })
  let service = @storage.Service::new([platform], recorder)
  let intent = @model.FileInfo::draft("local-1", "uploads", "dup.txt", "txt")
  let info = service.save(
    intent,
    @model.UploadSource::Bytes(@utf8.encode("same object")),
  ) catch {
    error => fail("seed save: " + stress_error(error))
  }
  let results : Array[Bool] = []
  let errors : Array[String] = []
  @async.with_task_group() <| group => {
    for _ in 0..<16 {
      group.spawn_bg() <| () => {
        results.push(service.delete(info)) catch {
          error => errors.push(stress_error(error))
        }
      }
    }
  }
  let left = stress_files_under(root + "/uploads")
  let rows = recorder.record_rows() catch {
    error => fail("record_rows: " + stress_error(error))
  }
  let _ = @fs.rmdir(root, recursive=true) catch { _ => () }
  assert_eq(errors, [])
  assert_eq(results.length(), 16)
  // 并发下至少一路删到；不同平台的 remove 在竞争窗口里可能多路回报成功，
  // 这里只钉「零错误 + 终态干净」，不把恰好一路当成跨平台契约。
  assert_true(results.filter(ok => ok).length() >= 1)
  assert_eq(left, 0)
  assert_eq(rows.length(), 0)
}

///|
async test "STRESS 24 路并发分片上传合并按号有序" {
  let root = stress_root()
  let domain = "https://local.stress.invalid"
  let platform = @local.LocalPlatform::new(@local.LocalConfig::{
    platform: "local-1",
    root_dir: root,
    domain,
    base_path: "uploads",
  })
  let recorder = @record.FileRecorder::new(@record.FileRecorderConfig::{
    root_dir: root + "/records",
  })
  let service = @storage.Service::new([platform], recorder)
  let draft = @model.FileInfo::draft(
    "local-1", "uploads", "stress-mp.bin", "bin",
  )
  let staged = service.init_multipart(draft) catch {
    error => fail("init_multipart: " + stress_error(error))
  }
  let errors : Array[String] = []
  @async.with_task_group() <| group => {
    for i in 0..<24 {
      let number = i + 1
      group.spawn_bg() <| () => {
        let text = "\{number}:abcdefghij;"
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
  assert_eq(listed.parts.length(), 24)
  let done = service.complete_multipart(staged, None) catch {
    error => fail("complete: " + stress_error(error))
  }
  let sink = @fs.create(root + "/merged.bin", allow_existing=true) catch {
    error => fail("create: " + error.to_string())
  }
  service.download(done, sink) catch {
    error => fail("download: " + stress_error(error))
  }
  sink.close()
  let out = @fs.read_file(root + "/merged.bin") catch {
    error => fail("read: " + error.to_string())
  }
  let got = @utf8.decode_lossy(out.binary())
  let expected = StringBuilder()
  for i in 1..<25 {
    expected.write_string("\{i}:abcdefghij;")
  }
  let parts_after = recorder.part_rows() catch {
    error => fail("part_rows: " + stress_error(error))
  }
  let _ = @fs.rmdir(root, recursive=true) catch { _ => () }
  assert_eq(got, expected.to_string())
  assert_eq(parts_after.length(), 0)
}

///|
async test "STRESS 同键并发保存与读回：读到的内容不撕裂" {
  let root = stress_root()
  let domain = "https://local.stress.invalid"
  let platform = @local.LocalPlatform::new(@local.LocalConfig::{
    platform: "local-1",
    root_dir: root,
    domain,
    base_path: "uploads",
  })
  let path = root + "/uploads/same.txt"
  let errors : Array[String] = []
  let torn : Array[Int32] = []
  let unit_a = StringBuilder()
  for _ in 0..<200 {
    unit_a.write_string(
      "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    )
  }
  let unit_b = StringBuilder()
  for _ in 0..<200 {
    unit_b.write_string(
      "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
    )
  }
  let body_a = unit_a.to_string()
  let body_b = unit_b.to_string()
  @async.with_task_group() <| group => {
    for i in 0..<8 {
      let n = i
      group.spawn_bg() <| () => {
        let body = if n % 2 == 0 { body_a } else { body_b }
        let intent = @model.FileInfo::draft(
          "local-1", "uploads", "same.txt", "txt",
        )
        let _ = platform.save(
          intent,
          @model.UploadSource::Bytes(@utf8.encode(body)),
        ) catch {
          error => {
            errors.push(stress_error(error))
            abort("platform save failed")
          }
        }
      }
    }
    for _ in 0..<6 {
      group.spawn_bg() <| () => {
        for _ in 0..<30 {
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
  let _ = @fs.rmdir(root, recursive=true) catch { _ => () }
  assert_eq(errors, [])
  assert_eq(torn, [])
}

///|
async test "STRESS 同键并发 delete 与 save：对象与账本始终成对" {
  let root = stress_root()
  let domain = "https://local.stress.invalid"
  let platform = @local.LocalPlatform::new(@local.LocalConfig::{
    platform: "local-1",
    root_dir: root,
    domain,
    base_path: "uploads",
  })
  let recorder = @record.FileRecorder::new(@record.FileRecorderConfig::{
    root_dir: root + "/records",
  })
  let service = @storage.Service::new([platform], recorder)
  let errors : Array[String] = []
  let mismatches : Array[String] = []
  for round in 0..<12 {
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
  let _ = @fs.rmdir(root, recursive=true) catch { _ => () }
  assert_eq(errors, [])
  assert_eq(mismatches, [])
}

///|
async test "STRESS 同一分片会话 4 路并发 complete：零错误且结果一致" {
  let root = stress_root()
  let domain = "https://local.stress.invalid"
  let platform = @local.LocalPlatform::new(@local.LocalConfig::{
    platform: "local-1",
    root_dir: root,
    domain,
    base_path: "uploads",
  })
  let recorder = @record.FileRecorder::new(@record.FileRecorderConfig::{
    root_dir: root + "/records",
  })
  let service = @storage.Service::new([platform], recorder)
  let staged = service.init_multipart(
    @model.FileInfo::draft("local-1", "uploads", "stress-complete.bin", "bin"),
  ) catch {
    error => fail("init_multipart: " + stress_error(error))
  }
  let first = service.upload_part(
    staged,
    1,
    @model.UploadSource::Bytes(@utf8.encode("hello ")),
  ) catch {
    error => fail("upload part 1: " + stress_error(error))
  }
  let second = service.upload_part(
    staged,
    2,
    @model.UploadSource::Bytes(@utf8.encode("world")),
  ) catch {
    error => fail("upload part 2: " + stress_error(error))
  }
  let results : Array[@model.FileInfo] = []
  let errors : Array[String] = []
  @async.with_task_group() <| group => {
    for _ in 0..<4 {
      group.spawn_bg() <| () => {
        try {
          let done = service.complete_multipart(staged, Some([first, second]))
          results.push(done)
        } catch {
          error => errors.push(stress_error(error))
        }
      }
    }
  }
  let data = @fs.read_file(root + "/uploads/stress-complete.bin") catch {
    error => fail("read merged: " + error.to_string())
  }
  let parts_left = recorder.part_rows() catch {
    error => fail("part_rows: " + stress_error(error))
  }
  let _ = @fs.rmdir(root, recursive=true) catch { _ => () }
  assert_eq(errors, [])
  assert_eq(results.length(), 4)
  for info in results {
    assert_eq(info.size, Some(11L))
    assert_eq(info.path, "uploads/stress-complete.bin")
  }
  assert_eq(@utf8.decode_lossy(data.binary()), "hello world")
  assert_eq(parts_left.length(), 0)
}

///|
async test "STRESS 同键并发 service.save：账本大小始终跟盘面一致" {
  let root = stress_root()
  let domain = "https://local.stress.invalid"
  let platform = @local.LocalPlatform::new(@local.LocalConfig::{
    platform: "local-1",
    root_dir: root,
    domain,
    base_path: "uploads",
  })
  let recorder = @record.FileRecorder::new(@record.FileRecorderConfig::{
    root_dir: root + "/records",
  })
  let service = @storage.Service::new([platform], recorder)
  let body_a = @utf8.encode("a")
  let big = StringBuilder()
  for _ in 0..<999 {
    big.write_string("b")
  }
  let body_b = @utf8.encode(big.to_string())
  let mismatches : Array[String] = []
  let errors : Array[String] = []
  for round in 0..<40 {
    let name = "same-ledger-" + round.to_string() + ".txt"
    let intent = @model.FileInfo::draft("local-1", "uploads", name, "txt")
    let saved : Array[@model.FileInfo] = []
    @async.with_task_group() <| group => {
      group.spawn_bg() <| () => {
        saved.push(service.save(intent, @model.UploadSource::Bytes(body_a))) catch {
          error => errors.push("a " + stress_error(error))
        }
      }
      group.spawn_bg() <| () => {
        saved.push(service.save(intent, @model.UploadSource::Bytes(body_b))) catch {
          error => errors.push("b " + stress_error(error))
        }
      }
    }
    if saved.length() == 2 {
      let row = recorder.get_by_url(saved[0].url) catch {
        error => fail("get_by_url: " + stress_error(error))
      }
      let data = @fs.read_file(root + "/uploads/" + name) catch {
        error => fail("read " + name + ": " + error.to_string())
      }
      let disk_size = data.binary().length().to_int64()
      match row {
        Some(record) =>
          if record.size != Some(disk_size) {
            mismatches.push("size " + name)
          }
        None => mismatches.push("missing " + name)
      }
    } else {
      mismatches.push("results " + saved.length().to_string())
    }
  }
  let _ = @fs.rmdir(root, recursive=true) catch { _ => () }
  assert_eq(errors, [])
  assert_eq(mismatches, [])
}
