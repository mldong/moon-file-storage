///|
// The recorder is verified through a second instance over the same root: that is
// the only shape which proves rows left the process and landed on disk. Row
// counts are read from the JSON Lines files directly, because "the write
// happened" is exactly what a memory-only recorder would fake.

///|
fn draft(url : String, size : Int64, status : String) -> @model.FileInfo {
  @model.FileInfo::{
    id: Some("id-" + url),
    url,
    size: Some(size),
    filename: "a.txt",
    original_filename: "a.txt",
    base_path: "uploads",
    path: "uploads/a.txt",
    ext: "txt",
    content_type: Some("text/plain"),
    platform: "local-1",
    th_url: None,
    th_filename: None,
    th_size: None,
    th_content_type: None,
    object_id: Some("obj"),
    object_type: Some("type"),
    metadata: Map([("k", "v")]),
    user_metadata: Map([("uk", "uv")]),
    th_metadata: Map([]),
    th_user_metadata: Map([]),
    attr: Map([("n", @json.to_json(1))]),
    file_acl: None,
    th_file_acl: None,
    hash_info: Some(@model.HashInfo::{
      md5: Some("md5"),
      sha1: None,
      sha256: None,
    }),
    upload_id: None,
    upload_status: Some(status),
    create_time: 1792000000000L,
  }
}

///|
fn part_on(
  platform : String,
  upload_id : String,
  number : Int32,
  etag : String,
) -> @model.FilePartInfo {
  @model.FilePartInfo::{
    platform,
    upload_id,
    part_number: number,
    size: 100L,
    etag,
  }
}

///|
fn part(
  upload_id : String,
  number : Int32,
  etag : String,
) -> @model.FilePartInfo {
  part_on("local-1", upload_id, number, etag)
}

///|
async fn fresh_root(case : String) -> String {
  let base = @fs.tmpdir(prefix="moonfs-recorder-" + case) catch {
    error => fail("tmpdir: " + error.to_string())
  }
  @fs.mkdir(base, recursive=true, allow_exist=true) catch {
    error => fail("mkdir: " + error.to_string())
  }
  base
}

///|
async fn remove_root(root : String) -> Unit {
  @fs.rmdir(root, recursive=true) catch {
    error => println("cleanup " + root + " raised " + error.to_string())
  }
}

///|
async fn line_count(path : String) -> Int32 {
  let exists = @fs.exists(path) catch {
    error => fail("stat: " + error.to_string())
  }
  if !exists {
    0
  } else {
    let data = @fs.read_file(path) catch {
      error => fail("read: " + error.to_string())
    }
    let text = @utf8.decode_lossy(data.binary())
    let mut rows = 0
    for line in text.split("\n") {
      if !line.is_empty() {
        rows = rows + 1
      }
    }
    rows
  }
}

///|
fn recorder_for(root : String) -> @file.FileRecorder {
  @file.FileRecorder::new(@file.FileRecorderConfig::{ root_dir: root, })
}

///|
fn error_name(error : @model.StorageError) -> String {
  match error {
    @model.StorageError::InvalidInput(_) => "InvalidInput"
    @model.StorageError::NotSupported(_) => "NotSupported"
    @model.StorageError::NotFound(_) => "NotFound"
    @model.StorageError::Platform(_) => "Platform"
    @model.StorageError::Recorder(_) => "Recorder"
  }
}

///|
async test "records survive a reopened recorder" {
  let root = fresh_root("reopen")
  let url = "https://files.invalid/uploads/a.txt"
  let saved = recorder_for(root).save(draft(url, 10L, "uploading")) catch {
    error => fail("save raised " + error_name(error))
  }
  let reopened = recorder_for(root).get_by_url(url) catch {
    error => fail("get_by_url raised " + error_name(error))
  }
  let rows = line_count(root + "/files.jsonl")
  remove_root(root)
  assert_true(saved)
  assert_eq(rows, 1)
  match reopened {
    Some(read_back) => assert_true(read_back == draft(url, 10L, "uploading"))
    None => fail("the reopened recorder found no record")
  }
}

///|
async test "saving the same url twice reports false and keeps one row" {
  let root = fresh_root("twice")
  let url = "https://files.invalid/uploads/dup.txt"
  let recorder = recorder_for(root)
  let first = recorder.save(draft(url, 1L, "uploading")) catch {
    error => fail("first save raised " + error_name(error))
  }
  let second = recorder.save(draft(url, 999L, "re-uploaded")) catch {
    error => fail("second save raised " + error_name(error))
  }
  let kept = recorder.get_by_url(url) catch {
    error => fail("get_by_url raised " + error_name(error))
  }
  let rows = line_count(root + "/files.jsonl")
  remove_root(root)
  assert_true(first)
  assert_true(!second)
  assert_eq(rows, 1)
  match kept {
    Some(info) => assert_eq(info.size, Some(1L))
    None => fail("the first record disappeared")
  }
}

///|
async test "update rewrites a row and never creates one" {
  let root = fresh_root("update")
  let url = "https://files.invalid/uploads/up.txt"
  let other = "https://files.invalid/uploads/never-recorded.txt"
  let recorder = recorder_for(root)
  let _ = recorder.save(draft(url, 2L, "uploading")) catch {
    error => fail("save raised " + error_name(error))
  }
  let _ = recorder.update(draft(url, 2L, "SUCCESS")) catch {
    error => fail("update raised " + error_name(error))
  }
  let _ = recorder.update(draft(other, 7L, "uploading")) catch {
    error => fail("update of an unknown url raised " + error_name(error))
  }
  let status = recorder.get_by_url(url) catch {
    error => fail("get_by_url raised " + error_name(error))
  }
  let ghost = recorder.get_by_url(other) catch {
    error => fail("get_by_url on the unknown url raised " + error_name(error))
  }
  let rows = line_count(root + "/files.jsonl")
  remove_root(root)
  match status {
    Some(info) => assert_eq(info.upload_status, Some("SUCCESS"))
    None => fail("update lost the record")
  }
  assert_true(ghost is None)
  assert_eq(rows, 1)
}

///|
async test "delete answers whether the row was there" {
  let root = fresh_root("delete")
  let url = "https://files.invalid/uploads/del.txt"
  let recorder = recorder_for(root)
  let _ = recorder.save(draft(url, 3L, "SUCCESS")) catch {
    error => fail("save raised " + error_name(error))
  }
  let removed = recorder.delete(url) catch {
    error => fail("delete raised " + error_name(error))
  }
  let again = recorder.delete(url) catch {
    error => fail("second delete raised " + error_name(error))
  }
  let found = recorder.get_by_url(url) catch {
    error => fail("get_by_url raised " + error_name(error))
  }
  let rows = line_count(root + "/files.jsonl")
  remove_root(root)
  assert_true(removed)
  assert_true(!again)
  assert_true(found is None)
  assert_eq(rows, 0)
}

///|
async test "parts are keyed by platform, upload id and part number" {
  let root = fresh_root("parts")
  let recorder = recorder_for(root)
  let _ = recorder.save_file_part(part("up-1", 1, "etag-a")) catch {
    error => fail("save part raised " + error_name(error))
  }
  let _ = recorder.save_file_part(part("up-1", 1, "etag-retry")) catch {
    error => fail("retry part raised " + error_name(error))
  }
  let _ = recorder.save_file_part(part("up-1", 2, "etag-b")) catch {
    error => fail("second part raised " + error_name(error))
  }
  let _ = recorder.save_file_part(part("up-2", 1, "other-upload")) catch {
    error => fail("other upload part raised " + error_name(error))
  }
  let before = recorder.part_rows() catch {
    error => fail("part_rows raised " + error_name(error))
  }
  let _ = recorder.delete_file_part_by_upload_id("local-1", "up-1") catch {
    error => fail("delete parts raised " + error_name(error))
  }
  let after = recorder.part_rows() catch {
    error => fail("part_rows raised " + error_name(error))
  }
  let rows = line_count(root + "/file_parts.jsonl")
  remove_root(root)
  assert_eq(before.length(), 3)
  assert_eq(before.map(p => p.etag).filter(e => e == "etag-retry").length(), 1)
  assert_eq(after.length(), 1)
  assert_eq(after[0].upload_id, "up-2")
  assert_eq(rows, 1)
}

///|
async test "a corrupt record raises instead of looking absent" {
  let root = fresh_root("corrupt")
  let recorder = recorder_for(root)
  let _ = recorder.save(
    draft("https://files.invalid/uploads/ok.txt", 4L, "SUCCESS"),
  ) catch {
    error => fail("save raised " + error_name(error))
  }
  @fs.write_file(root + "/files.jsonl", @utf8.encode("not json at all\n")) catch {
    error => fail("corrupt the file: " + error.to_string())
  }
  let outcome = try {
    let _ = recorder.get_by_url("https://files.invalid/uploads/ok.txt")
    "no-error"
  } catch {
    error => error_name(error)
  }
  remove_root(root)
  assert_eq(outcome, "Recorder")
}

///|
/// 不同后端可能给出同一个 upload_id 与 part_number：记录器必须按
/// `(platform, upload_id, part_number)` 隔离，保存不能互相覆盖，按会话清理也只能删
/// 当前后端的那一档。
async test "parts from different platforms sharing an upload id stay separate" {
  let root = fresh_root("parts-platform")
  let recorder = recorder_for(root)
  let _ = recorder.save_file_part(
    part_on("local-1", "shared-upload", 1, "local-first"),
  ) catch {
    error => fail("local part raised " + error_name(error))
  }
  let _ = recorder.save_file_part(
    part_on("s3-1", "shared-upload", 1, "s3-etag"),
  ) catch {
    error => fail("s3 part raised " + error_name(error))
  }
  let _ = recorder.save_file_part(
    part_on("local-1", "other-upload", 1, "other-etag"),
  ) catch {
    error => fail("other upload part raised " + error_name(error))
  }
  // 同一后端的重试仍替换旧行，不制造重复记录。
  let _ = recorder.save_file_part(
    part_on("local-1", "shared-upload", 1, "local-retry"),
  ) catch {
    error => fail("local retry raised " + error_name(error))
  }
  let before = recorder.part_rows() catch {
    error => fail("part_rows raised " + error_name(error))
  }
  let _ = recorder.delete_file_part_by_upload_id("local-1", "shared-upload") catch {
    error => fail("delete local parts raised " + error_name(error))
  }
  let after = recorder.part_rows() catch {
    error => fail("part_rows raised " + error_name(error))
  }
  let rows = line_count(root + "/file_parts.jsonl")
  remove_root(root)
  assert_eq(before.length(), 3)
  assert_eq(before.map(p => p.etag).filter(e => e == "local-retry").length(), 1)
  assert_eq(after.length(), 2)
  assert_eq(after.filter(p => p.platform == "s3-1").length(), 1)
  assert_eq(after.filter(p => p.platform == "s3-1")[0].etag, "s3-etag")
  assert_eq(after.filter(p => p.upload_id == "other-upload").length(), 1)
  assert_eq(rows, 2)
}

///|
/// 并发保存同一上传会话（以及两个后端同号的会话）时，每一条分片记录都必须
/// 留在盘上：读改写必须串行化，不能出现最后写者覆盖前一条。
async test "concurrent part saves keep every row" {
  let root = fresh_root("concurrent-parts")
  let recorder = recorder_for(root)
  let tasks : Array[async () -> Unit] = []
  for i in 0..<32 {
    let n = i
    tasks.push(async fn() {
      let platform = if n % 2 == 0 { "local-1" } else { "s3-1" }
      let part = part_on(
        platform,
        "shared-upload",
        n / 2 + 1,
        "etag-" + n.to_string(),
      )
      let _ = recorder.save_file_part(part) catch {
        error => fail("concurrent part raised " + error_name(error))
      }
    })
  }
  let _ = @async.all(tasks)
  let rows = recorder.part_rows() catch {
    error => fail("part_rows raised " + error_name(error))
  }
  let lines = line_count(root + "/file_parts.jsonl")
  remove_root(root)
  assert_eq(rows.length(), 32)
  assert_eq(lines, 32)
  assert_eq(rows.filter(p => p.platform == "local-1").length(), 16)
  assert_eq(rows.filter(p => p.platform == "s3-1").length(), 16)
}

///|
/// 多个记录器实例指向同一 root 时也必须串行：这模拟跨进程写者，验证的是锁文件
/// 而不是仅靠单实例内的 `Mutex`。
async test "concurrent file saves across recorder instances keep every row" {
  let root = fresh_root("concurrent-files")
  let tasks : Array[async () -> Unit] = []
  for i in 0..<24 {
    let n = i
    tasks.push(async fn() {
      let recorder = recorder_for(root)
      let url = "https://files.invalid/uploads/conc-" + n.to_string() + ".txt"
      let _ = recorder.save(draft(url, 10L, "SUCCESS")) catch {
        error => fail("concurrent save raised " + error_name(error))
      }
    })
  }
  let _ = @async.all(tasks)
  let rows = recorder_for(root).record_rows() catch {
    error => fail("record_rows raised " + error_name(error))
  }
  let lines = line_count(root + "/files.jsonl")
  remove_root(root)
  assert_eq(rows.length(), 24)
  assert_eq(lines, 24)
}

///|
/// 并发更新/删除不同 url：每个读改写都必须看到上一笔的结果，不能丢更新。
async test "concurrent updates and deletes keep the ledger consistent" {
  let root = fresh_root("concurrent-edit")
  let recorder = recorder_for(root)
  for i in 0..<24 {
    let url = "https://files.invalid/uploads/edit-" + i.to_string() + ".txt"
    let _ = recorder.save(draft(url, 1L, "uploading")) catch {
      error => fail("seed save raised " + error_name(error))
    }
  }
  let tasks : Array[async () -> Unit] = []
  for i in 0..<24 {
    let n = i
    tasks.push(async fn() {
      let url = "https://files.invalid/uploads/edit-" + n.to_string() + ".txt"
      if n % 3 == 0 {
        let _ = recorder.delete(url) catch {
          error => fail("concurrent delete raised " + error_name(error))
        }
      } else {
        let _ = recorder.update(draft(url, 99L, "UPDATED")) catch {
          error => fail("concurrent update raised " + error_name(error))
        }
      }
    })
  }
  let _ = @async.all(tasks)
  let rows = recorder.record_rows() catch {
    error => fail("record_rows raised " + error_name(error))
  }
  let lines = line_count(root + "/files.jsonl")
  remove_root(root)
  assert_eq(rows.length(), 16)
  assert_eq(lines, 16)
  assert_eq(rows.filter(r => r.upload_status == Some("UPDATED")).length(), 16)
  assert_eq(rows.filter(r => r.size == Some(99L)).length(), 16)
}

///|
/// 并发保存与按 `(platform, upload_id)` 清理交错：清理只能删自己的后端会话，
/// 另一后端同号会话与新会话必须完整留存。
async test "concurrent part saves and scoped cleanup do not cross platforms" {
  let root = fresh_root("concurrent-scope")
  let recorder = recorder_for(root)
  for i in 0..<8 {
    let _ = recorder.save_file_part(
      part_on("local-1", "shared", i + 1, "local-" + i.to_string()),
    ) catch {
      error => fail("seed local part raised " + error_name(error))
    }
    let _ = recorder.save_file_part(
      part_on("s3-1", "shared", i + 1, "s3-" + i.to_string()),
    ) catch {
      error => fail("seed s3 part raised " + error_name(error))
    }
  }
  let tasks : Array[async () -> Unit] = []
  tasks.push(async fn() {
    let _ = recorder.delete_file_part_by_upload_id("local-1", "shared") catch {
      error => fail("scoped delete raised " + error_name(error))
    }
  })
  for i in 8..<16 {
    let n = i
    tasks.push(async fn() {
      let _ = recorder.save_file_part(
        part_on("s3-1", "shared", n + 1, "s3-" + n.to_string()),
      ) catch {
        error => fail("s3 part raised " + error_name(error))
      }
    })
    tasks.push(async fn() {
      let _ = recorder.save_file_part(
        part_on("local-1", "other", n - 7, "other-" + n.to_string()),
      ) catch {
        error => fail("other part raised " + error_name(error))
      }
    })
  }
  let _ = @async.all(tasks)
  let rows = recorder.part_rows() catch {
    error => fail("part_rows raised " + error_name(error))
  }
  let lines = line_count(root + "/file_parts.jsonl")
  remove_root(root)
  assert_eq(rows.length(), 24)
  assert_eq(lines, 24)
  assert_eq(
    rows.filter(p => p.platform == "s3-1" && p.upload_id == "shared").length(),
    16,
  )
  assert_eq(
    rows
    .filter(p => p.platform == "local-1" && p.upload_id == "shared")
    .length(),
    0,
  )
  assert_eq(
    rows.filter(p => p.platform == "local-1" && p.upload_id == "other").length(),
    8,
  )
}

///|
/// 读写并发：更新期间另一个任务反复读记录，不能读到半截 JSON 或抛解析错误。
async test "concurrent readers never observe a partial record file" {
  let root = fresh_root("concurrent-read")
  let recorder = recorder_for(root)
  for i in 0..<8 {
    let url = "https://files.invalid/uploads/read-" + i.to_string() + ".txt"
    let _ = recorder.save(draft(url, 1L, "uploading")) catch {
      error => fail("seed save raised " + error_name(error))
    }
  }
  let bad_reads = @ref.Ref(0)
  let tasks : Array[async () -> Unit] = []
  for i in 0..<8 {
    let n = i
    tasks.push(async fn() {
      let url = "https://files.invalid/uploads/read-" + n.to_string() + ".txt"
      for round in 0..<4 {
        let _ = recorder.update(
          draft(url, (round + 2).to_int64() + 1L, "UPDATED"),
        ) catch {
          error => fail("update raised " + error_name(error))
        }
      }
    })
  }
  for _ in 0..<4 {
    tasks.push(async fn() {
      let _ = @async.all([
        async fn() {
          for _ in 0..<12 {
            let rows = recorder.record_rows() catch {
              _ => {
                bad_reads.val = bad_reads.val + 1
                []
              }
            }
            if rows.length() != 8 {
              bad_reads.val = bad_reads.val + 1
            }
          }
        },
      ])
    })
  }
  let _ = @async.all(tasks)
  let rows = recorder.record_rows() catch {
    error => fail("record_rows raised " + error_name(error))
  }
  remove_root(root)
  assert_eq(bad_reads.val, 0)
  assert_eq(rows.length(), 8)
}
