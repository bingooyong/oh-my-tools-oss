import Foundation
import Darwin

public enum PetRadarLoaderError: Error, Equatable { case invalid, unsafe, oversized, expired }
public enum PetRadarSnapshotLoader {
  public static func load(from url: URL, now: Date = Date(), expectedUID: uid_t = getuid()) throws -> PetRadarSnapshot? { var st=stat(); guard lstat(url.path,&st)==0 else { throw PetRadarLoaderError.invalid }; guard st.st_uid == expectedUID, st.st_nlink == 1, (st.st_mode & S_IFMT) == S_IFREG else { throw PetRadarLoaderError.unsafe }; guard st.st_size <= 65_536 else { throw PetRadarLoaderError.oversized }; let data=try Data(contentsOf:url); let snapshot=try JSONDecoder().decode(PetRadarSnapshot.self,from:data); guard snapshot.schemaVersion==1, snapshot.ttlSeconds >= 1 && snapshot.ttlSeconds <= 600, snapshot.updatedAtUnix.isFinite else { throw PetRadarLoaderError.invalid }; if now.timeIntervalSince1970 - snapshot.updatedAtUnix > Double(snapshot.ttlSeconds) { return nil }; return snapshot }
}
