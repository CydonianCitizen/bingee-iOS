import Foundation
for n in -10000...10000 {
 let s = Int64(n)*3155600000000
 let t=PortableInstant(epochSeconds:s,nanoseconds:123456789)!
 precondition(PortableInstant(iso8601:t.iso8601)==t)
 let day=CivilDate(epochDay:Int64(n)*36524000)!
 precondition(CivilDate(iso8601:day.iso8601)==day)
 precondition(day.utcPlus14Midnight.epochSeconds==day.epochDay*86400-50400)
 precondition(try! ExactJSONInteger.parseInt64("\(n*1000).0e-3").get().value==n)
}
for t in [PortableInstant.min,.max] {print(t.iso8601);precondition(PortableInstant(iso8601:t.iso8601)==t)}
precondition(CivilDate(iso8601:"1900-02-29")==nil)
precondition(PortableInstant(iso8601:"1969-12-31T23:59:59.999999999Z")!.adding(nanoseconds:1)!.epochSeconds==0)
precondition(PortableInstant.max.adding(seconds:.max)==nil)
for s in ["9223372036854775807","-9223372036854775808","9223372036854776000","1e9999999999999999999999","0e9999999999999999999999"] {print(s,ExactJSONInteger.parseInt64(s))}
print("20001 samples passed")
