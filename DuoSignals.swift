import Foundation

/// Snapshot of one matching vehicle report. Booleans remain nil for missing or contradictory data.
struct DuoSignals {
    var tyres:[Double?]=[nil,nil,nil,nil]
    var cabin:Double?
    var locked:Bool?
    var lockInferred=false
    var windows:[Bool?]=[nil,nil,nil,nil]
    var trunkOpen:Bool?
    var plugged:Bool?
    var isCharging=false
    var powerKW:Double?
    var remainingMinutes:Int?
    var isMoving=false
    var statusAt:Date?
    var note:String?

    @MainActor init(store:DriveStore, now:Date) {
        self.init(snapshot:store.synced,now:now,linked:store.connected && store.syncError==nil,
                  demo:store.isDemo)
    }

    init(snapshot:SyncedVehicle?, now:Date, linked:Bool, demo:Bool=false) {
        if demo {
            tyres=[255,257,259,261];cabin=21.5;locked=true
            windows=[false,false,false,false];trunkOpen=false;plugged=false
            note="演示数据";return
        }
        guard let snapshot,let point=snapshot.readings.last,
              point.at<=point.checked,point.checked<=now else {note="等待车辆上报";return}
        statusAt=point.at
        guard linked else {note="同步中断，车况待确认";return}
        let age=now.timeIntervalSince(point.at)
        guard age<=900 else {note="上报超过 15 分钟，状态待更新";return}
        let sides=["Driver","Passenger","DriverRear","PassengerRear"]
        let fields=snapshot.signals ?? [:]
        for index in sides.indices {
            let pressure=snapshot.tyres?.count==4 ? snapshot.tyres?[index] : fields["tyreStatus"+sides[index]]
            if let pressure,(100...500).contains(pressure) {tyres[index]=pressure}
        }
        if let temp=snapshot.cabin,(-50...85).contains(temp) {
            if let ms=fields["temperatureUpdateTime"] {
                let measured=Date(timeIntervalSince1970:ms/1000)
                if measured<=point.checked,(0...600).contains(now.timeIntervalSince(measured)) {cabin=temp}
                else {note="舱温测量时间已过期"}
            } else if age<=600 {
                cabin=temp;note="舱温测量时间未核实"
            }
        }
        guard !fields.isEmpty else {
            if snapshot.signals != nil {note="同次上报存在冲突，请核对车况"}
            return
        }
        if fields["trunkOpenStatus"]==0 {trunkOpen=false}
        if fields["trunkOpenStatus"]==1 {trunkOpen=true}
        let closed=sides.allSatisfy {fields["doorOpenStatus"+$0]==0}
        if closed {
            // A frameless window may drop while a door is open.
            windows=sides.map {side -> Bool? in
                guard let n=fields["winPos"+side],(0...100).contains(n) else {return nil}
                return n>0
            }
        }
        let locks=sides.map {fields["doorLockStatus"+$0]}
        if closed,fields["centralLockingStatus"]==2,locks.allSatisfy({$0==1}) {locked=true}
        if fields["centralLockingStatus"]==0,locks.allSatisfy({$0==0}) {locked=false}
        // Code 1 can also appear in motion, and is not calibrated across owner vehicles.
        if let speed=fields["speed"],(0...180).contains(speed),let gear=fields["gearAutoStatus"],
           let result=Self.connection(fields) {
            if speed>0 {
                guard age<=300,(gear==1 || gear==3),!result.connected else {return}
                isMoving=true;plugged=false
            } else if gear==0 {
                plugged=result.connected
                isCharging=result.charging
                if result.charging {
                    let dc=fields["dcDcConnectStatus"] != 0
                    if let v=fields[dc ? "dcChargePileUAct":"chargeUAct"],
                       let a=fields[dc ? "dcChargePileIAct":"chargeIAct"],v>0,a>0 {powerKW=v*a/1000}
                    if let t=fields["timeToFullyCharged"],(1...2045).contains(t),t.rounded()==t {
                        remainingMinutes=Int(t)
                    }
                }
            }
        }
    }

    // Keep parity with the private car's TelemetryFrame.chargingState. A connector
    // alone, zero power or increasing SOC does not establish active charging.
    private static func connection(_ fields:[String:Double]) -> (connected:Bool,charging:Bool)? {
        guard let ac=fields["statusOfChargerConnection"],let dc=fields["dcDcConnectStatus"],
              let state=fields["chargerState"],fields["disChargeConnectStatus"]==0,
              [0,1,2,3].contains(ac),[0,1,3,4,5].contains(dc),ac==0 || dc==0 else {return nil}
        let active=[2,15,16,24,28].contains(state)
        let connected=ac != 0 || dc != 0
        guard active || [0,1,3,4,6,25,26].contains(state),
              connected || state==0, ac==0 || (ac==3)==active,
              (fields["disChargeIAct"] ?? 0)==0,(fields["disChargeUAct"] ?? 0)==0 else {return nil}
        let a=fields["chargeIAct"],v=fields["chargeUAct"]
        let dcA=fields["dcChargePileIAct"],dcV=fields["dcChargePileUAct"]
        guard [a,v,dcA,dcV].compactMap({$0}).allSatisfy({(0...2000).contains($0)}) else {return nil}
        if dc==0 && ((dcA ?? 0)>0 || (dcV ?? 0)>0) {return nil}
        if !connected && (v ?? 0)>0 {return nil}
        if !active && ((a ?? 0)>0 || (dcA ?? 0)>0) {return nil}
        if active && (dc==0 ? a==0 || v==0 : dcA==0 || dcV==0) {return nil}
        return (connected,active)
    }
}
