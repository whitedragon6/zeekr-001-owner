import Foundation

// Standalone macOS tests. The adapter cannot make requests in this executable.
// swiftc PhoneFeed.swift Readings.swift OwnerFeed.swift Tests/PhoneStateTest.swift -o /tmp/owner-phone-tests
final class PhoneExchange: @unchecked Sendable {
    func cancel() {}
    func performRequest(_ data:Data) -> Data? {fatalError("unexpected network call")}
}

@main struct PhoneStateTest {
    static func main() throws {
        let now=Date(timeIntervalSince1970:1_800_000_000)
        let time:Int64=1_800_000_000_000
        for (charge,text) in [(64.5,"64.5%"),(76.0,"76%"),(0.0,"0%"),(100.0,"100%")] {
            let reading=CarReading(at:now,checked:now,soc:charge,range:nil,odometer:nil)
            precondition(reading.soc==charge && reading.batteryText.replacingOccurrences(of:",",with:".")==text)
        }
        var state=PhoneState(vin:"synthetic",session:[:])
        let first=PhoneSample(at:time-8000,checked:time-5000,battery_pct:71,range_km:340,
                              odometer_km:9000,tyres_kpa:[210,218,220,228],cabin_c:20)
        try state.accept(first,now:now)
        func sparse(_ at:Int64, _ battery:Double=71, range:Double?=nil) -> PhoneSample {
            PhoneSample(at:at,checked:time,battery_pct:battery,range_km:range,odometer_km:nil,
                        tyres_kpa:nil,cabin_c:nil)
        }
        try state.accept(sparse(first.at),now:now)
        let merged=state.queue[0]
        precondition(state.queue.count==1 && merged.checked==time && merged.range_km==340 &&
                     merged.odometer_km==9000 && merged.tyres_kpa==first.tyres_kpa && merged.cabin_c==20)
        for conflict in [sparse(first.at,70),sparse(first.at,range:341),sparse(first.at-1)] {
            do {try state.accept(conflict,now:now);fatalError("conflict accepted")}
            catch PhoneIssue.temporary {} catch PhoneIssue.delayed {}
        }
        precondition(state.queue.count==1 && state.queue.last?.battery_pct==71)
        try state.accept(sparse(first.at+1),now:now)
        precondition(state.queue.count==2 && state.queue.last?.range_km==nil && state.queue.last?.tyres_kpa==nil)
        precondition(!state.ready(at:now.addingTimeInterval(7),manual:true))
        precondition(state.ready(at:now.addingTimeInterval(8),manual:true))
        precondition(!state.ready(at:now.addingTimeInterval(24),manual:false))
        precondition(PhoneState.controlDelay(last:now,now:now.addingTimeInterval(2))==6)
        precondition(PhoneState.controlDelay(last:now,now:now.addingTimeInterval(10))==0)
        precondition(PhoneState.controlDelay(last:now,now:now.addingTimeInterval(-100))==8)
        state.fail(.network,now:now)
        precondition(!state.ready(at:now,manual:true) && state.ready(at:now,manual:false,networkReturned:true))
        state.fail(.limited,now:now)
        precondition(!state.ready(at:now.addingTimeInterval(899),manual:true,networkReturned:true))
        precondition(state.ready(at:now.addingTimeInterval(900),manual:true))
        state.fail(.temporary,now:now,serverDelay:1800)
        precondition(!state.ready(at:now.addingTimeInterval(1799),manual:true,networkReturned:true))
        precondition(state.ready(at:now.addingTimeInterval(1800),manual:false))
        state.fail(.limited,now:now,serverDelay:999999)
        precondition(state.retryAfter==now.addingTimeInterval(86400))
        state.fail(.auth,now:now)
        precondition(!state.ready(at:now.addingTimeInterval(3600),manual:true,networkReturned:true))
        for i:Int64 in 2...65 {try state.accept(sparse(first.at+i),now:now)}
        let saved=try PropertyListEncoder().encode(state)
        let restored=try PropertyListDecoder().decode(PhoneState.self,from:saved)
        precondition(restored.binding==state.binding && restored.queue.count==48 &&
                     restored.queue.first?.at==first.at+18 && restored.lastFailure==nil && !restored.needsLogin)
        print("Phone state: duplicate and partial fields, stale and conflicting points, rate limits, queue and restore passed.")
    }
}
