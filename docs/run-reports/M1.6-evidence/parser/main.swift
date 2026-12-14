import Foundation
enum PortableStore { enum ImportVersion { case v1,v2,v3 } }
func parse(_ data:Data) throws {
 try StrictJSONReader.withReader(data:data) { try $0.skipValue(path:"$.unknown") }
}
for n in [256,512,1024,2048,4096] {
 let obj="{"+(0..<n).map{"\"key\($0)\":0"}.joined(separator:",")+"}"
 let data=Data(("["+Array(repeating:obj,count:65536/n).joined(separator:",")+"]").utf8)
 let start=Date()
 try parse(data)
 print(n,data.count,Date().timeIntervalSince(start))
}
for s in [#"{"a":1,"\u0061":2}"#,#"{"é":1,"e\u0301":2}"#,#"["\ud800"]"#,"[0,]","1 2",String(repeating:"9",count:1025),#"["\u0000","😀"]"#] {
 do {try parse(Data(s.utf8));print("accepted",s.prefix(25))}catch{print(error)}
}
var src=MemoryBackupByteSource(Data([0,49,50]).dropFirst())
print("slice start",Data([0,49,50]).dropFirst().startIndex)
fflush(stdout)
print(try src.readChunk(maxBytes:1))
