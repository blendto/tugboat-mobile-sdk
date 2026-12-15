import Foundation
#if canImport(MachO)
import MachO
#endif

/// The `buildId` of every error: the main executable's Mach-O `LC_UUID`, in
/// the form `dwarfdump --uuid` and the dSYM print (`8-4-4-4-12`, upper
/// case), so a stack can be symbolicated against that build's dSYM later.
/// Read once, before any error needs it.
enum BuildId {
  static let main: String? = readMainExecutable()

  static func readMainExecutable() -> String? {
    #if canImport(MachO)
    for index in 0..<_dyld_image_count() {
      guard let header = _dyld_get_image_header(index), header.pointee.filetype == UInt32(MH_EXECUTE) else {
        continue
      }
      return uuid(of: header)
    }
    #endif
    return nil
  }

  #if canImport(MachO)
  /// The `LC_UUID` of a loaded 64-bit image; nil when it has none.
  static func uuid(of header: UnsafePointer<mach_header>) -> String? {
    guard header.pointee.magic == MH_MAGIC_64 else { return nil }
    var command = UnsafeRawPointer(header).advanced(by: MemoryLayout<mach_header_64>.size)
    for _ in 0..<header.pointee.ncmds {
      let load = command.load(as: load_command.self)
      if load.cmd == UInt32(LC_UUID) {
        let uuid = command.load(as: uuid_command.self).uuid
        return UUID(uuid: uuid).uuidString
      }
      command = command.advanced(by: Int(load.cmdsize))
    }
    return nil
  }
  #endif
}
