import Foundation
enum PortableStore { enum ImportVersion { case v1,v2,v3 } }
func parse(_ data:Data) throws {
 try StrictJSONReader.withReader(data:data) { try $0.skipValue(path:"$.unknown") }
}
import CryptoKit
let obj="{"+(0..<4096).map{"\"key\($0)\":0"}.joined(separator:",")+"}"
for count in [1,2,4,8,16] {
 let data=Data(("["+Array(repeating:obj,count:count).joined(separator:",")+"]").utf8)
 let hash=SHA256.hash(data:data)
 let start=ContinuousClock.now
 try parse(data)
 let elapsed=ContinuousClock.now-start
 print(count*4096,data.count,elapsed,hash)
}
