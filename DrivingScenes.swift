import Foundation

// Only Shanghai city-centre ERA5 daily mean temperatures. All matching is local.
struct DrivingScenes {
    static let temperatures: [String:Double] = {
        guard let url=Bundle.main.url(forResource:"ShanghaiDaily",withExtension:"json"),
              let data=try? Data(contentsOf:url) else {return [:]}
        return (try? JSONDecoder().decode([String:Double].self,from:data)) ?? [:]
    }()
    static let distances=["不足 20","20 至不足 50","50 至不足 100","100 及以上"]
    static let bands=["偏冷","温和","炎热"]
    static let limits=["< 10°C","10 至 < 25°C","≥ 25°C"]
    static func band(_ c:Double)->Int { c<10 ? 0:c<25 ? 1:2 }
    static func group(_ km:Double)->Int { km<20 ? 0:km<50 ? 1:km<100 ? 2:3 }

    struct Bucket {
        var count=0, km=0.0, energy=0.0
        var rate:Double? {count>=8 && km>=60 ? energy*100/km:nil}
        mutating func add(_ distance:Double,_ used:Double){
            count+=1;km+=distance;energy+=used
        }
    }
    struct Curve {
        var all=Bucket()
        var b=Array(repeating:Bucket(),count:4)
        var rates:[Double]? {
            guard all.count>=30,let base=all.rate else {return nil}
            let values=b.map{$0.rate ?? base}
            // Interpolate energy, so increasing the planned distance never reduces the result.
            for (i,edge) in Self.bridges.enumerated() {
                if values[i]*edge.0 > values[i+1]*edge.1 {return nil}
            }
            return values
        }
        static let bridges=[(15.0,25.0),(45.0,55.0),(90.0,110.0)]
        mutating func add(_ km:Double,_ used:Double) {
            all.add(km,used);b[DrivingScenes.group(km)].add(km,used)
        }
        func estimate(_ distance:Double)->Double? {
            guard distance.isFinite,distance>0,let rates else {return nil}
            for (i,(a,z)) in Self.bridges.enumerated() where (a...z).contains(distance) {
                let t=(distance-a)/(z-a)
                return (a*rates[i]*(1-t)+z*rates[i+1]*t)/100
            }
            return distance*rates[DrivingScenes.group(distance)]/100
        }
    }
    struct Check {
        var n=0, baseline=0.0, estimate=0.0, truth=0.0
        var mae:Double { estimate/Double(max(1,n)) }
        var before:Double { baseline/Double(max(1,n)) }
        var wape:Double? {truth>0 ? 100*estimate/truth:nil}
        mutating func score(_ curve:Curve,km:Double,y:Double){
            guard let ref=curve.all.rate,let pred=curve.estimate(km) else{return}
            n+=1;truth+=y;estimate+=abs(pred-y);baseline+=abs(ref*km/100-y)
        }
    }

    private(set) var curve=Curve()
    private(set) var byTemperature=Array(repeating:Curve(),count:3)
    private(set) var stationary=Array(repeating:[Double](),count:3)
    private(set) var held=Check(), rolling=Check()
    private(set) var maxKM=0.0
    private(set) var matched=0
    private(set) var trainingDays=0
    private(set) var lastMonth=""
    var ready:Bool {curve.rates != nil && curve.b.allSatisfy{$0.rate != nil} && held.n>=15 &&
        rolling.n>=30 && held.mae<held.before && rolling.mae<rolling.before}
    func prediction(_ distance:Double)->Double? {
        guard ready,distance<=maxKM else {return nil}
        return curve.estimate(distance)
    }
    func typicalParked(_ band:Int)->Double? {
        let values=stationary[band]
        guard values.count>=8 else {return nil}
        return (values[values.count/2]+values[(values.count-1)/2])/2
    }

    init(months:[EnergyMonth], temperatures:[String:Double]=Self.temperatures) {
        let dated=months.filter{ $0.detail?.daily?.isEmpty == false }.sorted{$0.month<$1.month}
        lastMonth=dated.last?.month ?? ""
        var frozen=Curve()
        for (i,m) in dated.enumerated() {
            let prior=curve
            if i == dated.count-3 {frozen=prior;trainingDays=prior.all.count}
            for d in m.detail?.daily ?? [] {
                let date=m.month+String(format:"-%02d",d.day)
                let t=temperatures[date].flatMap{(-60.0...65.0).contains($0) ? Self.band($0):nil}
                if let t,let power=d.stationary,power.isFinite,power>=0 {stationary[t].append(power)}
                guard let km=d.km,km>0,km.isFinite,let energy=d.moving,energy>=0,energy.isFinite,d.total==nil else{continue}
                if i>=dated.count-3 {held.score(frozen,km:km,y:energy)}
                if i>=4 {rolling.score(prior,km:km,y:energy)}
                curve.add(km,energy)
                maxKM=max(maxKM,km)
                if let t {byTemperature[t].add(km,energy);matched+=1}
            }
        }
        for i in stationary.indices {stationary[i].sort()}
    }
}
