///|
fn stress_err(error : @model.StorageError) -> String {
  match error {
    @model.StorageError::InvalidInput(d) => "InvalidInput: " + d
    @model.StorageError::NotSupported(d) => "NotSupported: " + d
    @model.StorageError::NotFound(d) => "NotFound: " + d
    @model.StorageError::Platform(d) => "Platform: " + d
    @model.StorageError::Recorder(d) => "Recorder: " + d
  }
}

///|
/// 高并发压测：多实例 FileRecorder 在同一 root 上混合 save/update/delete/分片写删/读回。
/// 判据是最终账本行集合与操作结果严格对账：不丢行、不重复、不读到半截 JSON。

///|
fn stress_part(
  platform : String,
  upload_id : String,
  number : Int32,
) -> @model.FilePartInfo {
  @model.FilePartInfo::{
    platform,
    upload_id,
    part_number: number,
    size: 1L,
    etag: "e-" + upload_id + "-" + number.to_string(),
  }
}

///|
async test "STRESS 多实例混合并发写读 40 路：账本与操作对账零偏差" {
  let root = @fs.tmpdir(prefix="moonfs-rec-stress") catch {
    error => fail("tmpdir: " + error.to_string())
  }
  @fs.mkdir(root, recursive=true, allow_exist=true) catch {
    error => fail("mkdir: " + error.to_string())
  }
  let errors : Array[String] = []
  let failed_reads = @ref.Ref(0)
  @async.with_task_group() <| group => {
    for i in 0..<40 {
      let n = i
      group.spawn_bg() <| () => {
        // 每次换一个新实例，逼跨实例锁而非单实例 gate 生效
        let recorder = @file.FileRecorder::new(@file.FileRecorderConfig::{
          root_dir: root,
        })
        let url = "https://stress.invalid/u/" + n.to_string()
        let intent = @model.FileInfo::draft(
          "local-1",
          "uploads",
          "f-" + n.to_string(),
          "txt",
        )
        let info = intent.stamped(@model.Stamp::{
          platform: None,
          path: Some("uploads/f-" + n.to_string() + ".txt"),
          url: Some(url),
          size: Some(1L),
          create_time: Some(1L),
          upload_id: None,
          upload_status: None,
          user_metadata: None,
        })
        let saved = recorder.save(info) catch {
          _ => {
            errors.push("save " + n.to_string())
            false
          }
        }
        if saved {
          if n % 4 == 0 {
            let _ = recorder.delete(url) catch {
              _ => {
                errors.push("delete " + n.to_string())
                false
              }
            }
          } else if n % 4 == 1 {
            let updated = intent.stamped(@model.Stamp::{
              platform: None,
              path: Some("uploads/f-" + n.to_string() + ".txt"),
              url: Some(url),
              size: Some(99L),
              create_time: Some(1L),
              upload_id: None,
              upload_status: Some("DONE"),
              user_metadata: None,
            })
            let _ = recorder.update(updated) catch {
              _ => errors.push("update " + n.to_string())
            }
          }
          let _ = recorder.save_file_part(
            stress_part("local-1", "up-" + (n % 5).to_string(), n),
          ) catch {
            _ => errors.push("part " + n.to_string())
          }
        } else {
          errors.push("save duplicate " + n.to_string())
        }
      }
    }
    for _ in 0..<8 {
      group.spawn_bg() <| () => {
        let recorder = @file.FileRecorder::new(@file.FileRecorderConfig::{
          root_dir: root,
        })
        for _ in 0..<12 {
          let rows = recorder.record_rows() catch {
            _ => {
              failed_reads.val = failed_reads.val + 1
              []
            }
          }
          if rows.any(row => row.url.is_empty()) {
            failed_reads.val = failed_reads.val + 1
          }
          let parts = recorder.part_rows() catch {
            _ => {
              failed_reads.val = failed_reads.val + 1
              []
            }
          }
          if parts.any(p => p.etag.is_empty()) {
            failed_reads.val = failed_reads.val + 1
          }
        }
      }
    }
  }
  assert_eq(errors, [])
  assert_eq(failed_reads.val, 0)
  let recorder = @file.FileRecorder::new(@file.FileRecorderConfig::{
    root_dir: root,
  })
  let rows = recorder.record_rows() catch {
    error => fail("final record_rows: " + stress_err(error))
  }
  let parts = recorder.part_rows() catch {
    error => fail("final part_rows: " + stress_err(error))
  }
  let _ = @fs.rmdir(root, recursive=true) catch { _ => () }
  // 40 条里每 4 条删 1 条（10 条删）= 30 条活行；每 4 条更新 1 条（10 条 DONE）
  assert_eq(rows.length(), 30)
  assert_eq(rows.filter(r => r.upload_status == Some("DONE")).length(), 10)
  assert_eq(rows.filter(r => r.size == Some(99L)).length(), 10)
  // 每个 (platform, upload_id, part_number) 唯一：n % 5 5 个会话 × 每会话 8 片 = 40 行
  assert_eq(parts.length(), 40)
}
