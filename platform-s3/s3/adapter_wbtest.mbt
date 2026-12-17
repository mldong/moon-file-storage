///|
/// Offline white-box checks for the S3 adapter: error classification, URL/key
/// helpers and local refusal rules (no network or credentials required).
fn wb_error_text(error : @model.StorageError) -> String {
  match error {
    @model.StorageError::InvalidInput(m) => "InvalidInput:" + m
    @model.StorageError::NotSupported(m) => "NotSupported:" + m
    @model.StorageError::NotFound(m) => "NotFound:" + m
    @model.StorageError::Platform(m) => "Platform:" + m
    @model.StorageError::Recorder(m) => "Recorder:" + m
  }
}

///|
fn wb_service(status : Int32, code : String, message : String) -> @sdk.S3Error {
  @sdk.S3Error::Service(@sdk.ServiceError::{
    status_code: status,
    code,
    message,
    request_id: Some("reqid-stub"),
    host_id: None,
    resource: Some("/bucket/key"),
  })
}

///|
test "s3 adapter offline error classification and key helpers" {
  // 404 / NoSuchKey are absence; other statuses stay real failures.
  assert_true(is_absent(wb_service(404, "NoSuchKey", "")))
  assert_true(is_absent(wb_service(404, "", "")))
  assert_false(is_absent(wb_service(403, "AccessDenied", "denied")))
  assert_false(is_absent(@sdk.S3Error::InvalidRequest("bad")))
  let denied = wb_error_text(
    map_error(wb_service(403, "AccessDenied", "denied")),
  )
  assert_true(denied.has_prefix("Platform:s3 403 AccessDenied: denied"))
  assert_eq(
    wb_error_text(map_error(@sdk.S3Error::InvalidConfig("bad config"))),
    "InvalidInput:s3 config: bad config",
  )
  assert_eq(
    wb_error_text(map_error(@sdk.S3Error::InvalidRequest("bad request"))),
    "InvalidInput:s3 request: bad request",
  )
  // Empty keys are refused locally before any request.
  let blank = require_key("") catch { err => wb_error_text(err) }
  assert_eq(blank, "InvalidInput:s3 object needs a key")
  assert_eq(require_key("a/b.txt"), "a/b.txt")
  // URL/key helpers round-trip.
  assert_eq(
    key_of_url(
      "https://files.example.invalid", "https://files.example.invalid/a/b.txt",
    ),
    Some("a/b.txt"),
  )
  assert_eq(
    key_of_url("https://files.example.invalid", "https://other.invalid/a"),
    None,
  )
  assert_eq(parent_of_key("a/b/c.txt"), "a/b")
  assert_eq(file_name_of_key("a/b/c.txt"), "c.txt")
  assert_eq(ext_of_key("a/b/c.tar.gz"), "gz")
  // Path sources are refused for S3 uploads without touching the network.
  let path_err = try {
    let _ = part_body(@model.UploadSource::Path("nowhere.bin"))
    "no-error"
  } catch {
    err => wb_error_text(err)
  }
  assert_true(path_err.has_prefix("NotSupported:"))
  let (_, size) = part_body(@model.UploadSource::Bytes(b"abc")) catch {
    err => fail("bytes part body raised " + wb_error_text(err))
  }
  assert_eq(size, 3L)
}
