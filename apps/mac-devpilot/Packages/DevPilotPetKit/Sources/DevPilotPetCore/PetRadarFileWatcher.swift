import Foundation
import Darwin

public final class PetRadarFileWatcher: @unchecked Sendable {
  private let directory: URL; private let queue: DispatchQueue; private var fd: Int32 = -1; private var source: DispatchSourceFileSystemObject?; private let callback: @Sendable (PetRadarSnapshot?) -> Void
  public init(directory: URL, callback: @escaping @Sendable (PetRadarSnapshot?) -> Void) { self.directory=directory; self.callback=callback; self.queue=DispatchQueue(label:"devpilot.pet.radar.watcher") }
  deinit { stop() }
  public func start() { guard source == nil else { return }; fd=open(directory.path,O_EVTONLY); guard fd>=0 else{return}; let s=DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.write,.rename,.attrib],queue:queue); s.setEventHandler { [weak self] in guard let self else{return}; let url=self.directory.appendingPathComponent("radar.v1.json"); self.callback(try? PetRadarSnapshotLoader.load(from:url)) }; s.setCancelHandler { [weak self] in if let fd=self?.fd, fd>=0 { close(fd); self?.fd = -1 } }; source=s; s.resume() }
  public func stop() { if let source { source.cancel(); self.source=nil } else if fd>=0 { close(fd); fd = -1 } }
}
