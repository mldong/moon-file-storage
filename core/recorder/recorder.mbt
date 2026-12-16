///|
/// The upload-record port. File rows are keyed by `url`; part rows belong to a
/// session scoped by `(platform, upload_id)`: two backends that happen to hand
/// out the same `upload_id` or `part_number` must not overwrite or delete each
/// other's rows.
///
/// Implementations must serialize concurrent read-modify-write operations over
/// the same store (or make them equivalently atomic): concurrent multipart
/// uploads and object saves must not lose rows or expose half-written state.
pub(open) trait Recorder {
  async fn save(Self, @model.FileInfo) -> Bool raise @model.StorageError
  async fn update(Self, @model.FileInfo) -> Unit raise @model.StorageError
  async fn get_by_url(Self, String) -> @model.FileInfo? raise @model.StorageError
  async fn delete(Self, String) -> Bool raise @model.StorageError
  async fn save_file_part(Self, @model.FilePartInfo) -> Unit raise @model.StorageError
  /// 按后端与会话号清理分片记录：只删 `(platform, upload_id)` 这一会话的行，
  /// 不能波及另一后端里恰好同号的会话。
  async fn delete_file_part_by_upload_id(Self, String, String) -> Unit raise @model.StorageError
}
