import CoreFoundation
import Foundation

// Imported trips stay separate from SOC observations and monthly totals.
struct ReportRecord: Codable, Hashable, Identifiable {
    var stamp: String   // yyyy-MM or yyyy-MM-dd HH:mm, China local time. Empty drafts need review.
    let distance: Double
    let energy: Double?
    var dynamic: Double?
    var partial: Bool
    var detail: MonthDetail?
    var trip: Bool { stamp.count > 7 }
    var id: String { stamp }
    var month: EnergyMonth? {
        guard !trip, !stamp.isEmpty, let energy else {return nil}
        return EnergyMonth(month:stamp,distance:distance,energy:energy,dynamic:dynamic,partial:partial,detail:detail)
    }
    init(_ stamp:String, _ distance:Double, _ energy:Double?, _ dynamic:Double?, partial:Bool=false) {
        self.stamp=stamp; self.distance=distance; self.energy=energy
        self.dynamic=dynamic; self.partial=partial
    }
    init(_ m:EnergyMonth) { self.init(m.month,m.distance,m.energy,m.dynamic,partial:m.partial);detail=m.detail }

    private static var calendar:Calendar {
        var c=Calendar(identifier:.gregorian)
        c.timeZone=TimeZone(identifier:"Asia/Shanghai")!
        return c
    }
    static func monthKey(_ date:Date = Date(), offset:Int=0)->String {
        let c=calendar
        let d=c.date(byAdding:.month,value:offset,to:date) ?? date
        return String(format:"%04d-%02d",c.component(.year,from:d),c.component(.month,from:d))
    }
    private static func dateKey(_ s:String, trip:Bool)->String? {
        let tokens=s.split(whereSeparator:{!"0123456789".contains($0)}).compactMap{Int($0)}
        guard (trip ? (5...6).contains(tokens.count):tokens.count==2),
              (2021...2100).contains(tokens[0]), (1...12).contains(tokens[1]) else {return nil}
        let y=tokens[0], m=tokens[1]
        guard trip else {return String(format:"%04d-%02d",y,m)}
        let day=tokens[2], h=tokens[3], min=tokens[4]
        let c=calendar
        guard (1...31).contains(day),(0...23).contains(h),(0...59).contains(min),
              tokens.count==5 || (0...59).contains(tokens[5]),
              let d=c.date(from:DateComponents(year:y,month:m,day:day,hour:h,minute:min)),
              c.component(.day,from:d)==day, d<=Date() else {return nil}
        return String(format:"%04d-%02d-%02d %02d:%02d",y,m,day,h,min)
    }
    var valid:Bool {
        guard distance.isFinite, (0...100000).contains(distance),
              dynamic.map({ (0.01...150).contains($0) }) ?? true,
              energy.map({ (0...50000).contains($0) }) ?? trip else {return false}
        if trip {
            guard distance>0, distance<=3000, energy.map({$0<=500}) ?? (dynamic != nil),
                  Self.dateKey(stamp,trip:true)==stamp else {return false}
        } else {
            guard let energy, stamp.isEmpty || (Self.dateKey(stamp,trip:false)==stamp && stamp<=Self.monthKey()),
                  stamp != Self.monthKey() || partial else {return false}
            if let dynamic, distance>0, energy + 0.05 + 0.005*(dynamic+distance) < distance*dynamic/100 {return false}
            if distance>10 && energy==0 {return false}
            if let detail, !detail.valid(km:distance,kWh:energy,days:month?.dayCount ?? 31) {return false}
        }
        return true
    }

    // Reject ambiguous frames instead of pairing numbers across cards or across frames.
    static func recognize(_ lines:[String])->Self? {
        let input=lines.map { $0.precomposedStringWithCompatibilityMapping.lowercased() }
        let rows=input.map { $0.filter{!$0.isWhitespace && $0 != ","} }.filter{!$0.isEmpty}
        let all=rows.joined(separator:"\n")
        let isTrip=["行程详情","行程明细","单次行程","本次行程"].contains(where:all.contains)
        guard isTrip || ["用车报告","行程统计","行程报告","月度报告","月度行程","月数据","月报"].contains(where:all.contains) else {return nil}
        func matches(_ pattern:String, _ input:String)->[String] {
            guard let re=try? NSRegularExpression(pattern:pattern) else {return []}
            return re.matches(in:input,range:NSRange(input.startIndex...,in:input)).compactMap{m in
                Range(m.range(at:1),in:input).map{String(input[$0])}
            }
        }
        let dPattern=#"(?<!\d)(20\d{2}\s*[年./-]\s*\d{1,2}\s*(?:月|[./-])\s*\d{1,2}(?:\s*日|\s+|t)\s*[0-2]?\d:\d{2})"#
        let mPattern=#"(?<!\d)(20\d{2}(?:年\d{1,2}月|[./-]\d{1,2}))(?![./-]\d|\d)"#
        var stamp=""
        if isTrip {
            let stamps=Set(matches(dPattern,input.joined(separator:"\n")))
            guard stamps.count==1,let key=stamps.first.flatMap({dateKey($0,trip:true)}) else {return nil}
            stamp=key
        } else {
            let months=Set(matches(mPattern,all))
            guard months.count<=1 else {return nil}
            if let date=months.first {
                guard let key=dateKey(date,trip:false) else {return nil}
                stamp=key
            }
        }
        let normalized=rows.joined(separator:"\n")
        func metric(_ labels:String,_ unit:String)->Set<Double> {
            let n=#"(\d{1,6}(?:\.\d{1,3})?)\n?(?:"# + unit + ")"
            let label="(?:"+labels+")"
            let a=matches("(?m)^"+n+"[:：]?\\n?"+label+"[?？]?$",normalized)
            let b=matches("(?m)^"+label+"[:：]?\\n?"+n+"$",normalized)
            return Set((a+b).compactMap(Double.init))
        }
        let km=metric(isTrip ? "行程里程|行驶里程|行驶距离|里程|总里程|本次里程":"总里程|月总里程|行驶里程|累计行驶里程|本月里程","km|公里")
        let kWh=metric(isTrip ? "耗电量|行程电耗|总电耗|行驶电耗|消耗电量|电耗":"总电耗|总耗电量|月总电耗|本月电耗","kw[hn]|度")
        let rate=metric("平均动态百公里电耗|动态百公里电耗|平均动态电耗|平均百公里电耗|百公里电耗","kw[hn]/100(?:km|公里)|度/100公里")
        guard km.count==1,let distance=km.first, kWh.count<=1, rate.count<=1,
              isTrip ? (!kWh.isEmpty || !rate.isEmpty) : !kWh.isEmpty else {return nil}
        let p = !isTrip && (stamp.isEmpty || stamp==monthKey() || all.contains("截至") || all.contains("本月数据"))
        var row=Self(stamp,distance,kWh.first,rate.first,partial:p)
        if !isTrip, all.contains("用车报告") {
            func before(_ label:String,_ unit:String)->Double? {
                guard let i=rows.firstIndex(of:label),i>0,rows[i-1].hasSuffix(unit) || unit.isEmpty else {return nil}
                return Double(rows[i-1].dropLast(unit.count))
            }
            guard let trips=before("出行次数","次").flatMap(Int.init(exactly:)),let hours=before("用车时长","h"),
                  let farthest=before("单次最远距离","km"),let longest=before("单次最高时长","h"),
                  let moving=before("动态电耗","kwh"),let charges=(before("充电次数","") ?? before("充电次数","次")).flatMap(Int.init(exactly:))
            else {return nil}
            row.detail=MonthDetail(trips:trips,hours:hours,farthest:farthest,longest:longest,moving:moving,charges:charges)
        }
        return row.valid ? row:nil
    }
}

extension ReportRecord {
    enum Issue: LocalizedError {
        case unsupported, invalid(Int), conflict, storage
        var errorDescription: String? {
            switch self {
            case .unsupported: return "未找到可用的日期、里程和电耗列。请选择包含表头的 CSV 表格。"
            case .invalid(let n): return "第 \(n) 行的时间、单位或数值不完整。请核对原表，尚未写入。"
            case .conflict: return "记录冲突或有未确认的日期，请重新核对。未改动原记录。"
            case .storage: return "无法写入本机记录，请解锁设备并检查可用空间后重试。"
            }
        }
    }
    static func csv(_ data:Data)throws->[Self] {
        guard data.count<=8_388_608 else {throw Issue.unsupported}
        var source=String(data:data,encoding:.utf8)
        if data.starts(with:[0xff,0xfe]) || data.starts(with:[0xfe,0xff]) {source=String(data:data,encoding:.utf16)}
        if source==nil {
            let gb=CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
            source=String(data:data,encoding:String.Encoding(rawValue:gb))
        }
        guard let source, !source.contains("\0") else {throw Issue.unsupported}
        let lines=source.split(whereSeparator:\.isNewline)
        guard (2...20001).contains(lines.count),let header=lines.first else {throw Issue.unsupported}
        let delimiter:Character = header.contains("\t") ? "\t" : header.contains(",") ? "," : ";"
        func parse(_ s:Substring)throws->[String] {
            var result=[String](), cell="", quote=false
            for c in s {
                if c=="\"" {quote.toggle()}
                else if c==delimiter && !quote {result.append(cell);cell=""}
                else {cell.append(c)}
            }
            guard !quote else {throw Issue.unsupported}
            return (result+[cell]).map{$0.trimmingCharacters(in:.whitespaces)}
        }
        let cols=try parse(header).map { s in
            s.precomposedStringWithCompatibilityMapping.lowercased()
             .filter{!$0.isWhitespace && $0 != "\u{feff}"}
             .replacingOccurrences(of:#"\((km|公里|kwh|度|kwh/100km|度/100公里)\)$"#,with:"",options:.regularExpression)
        }
        func col(_ names:[String])throws->Int? {
            let positions=cols.indices.filter{names.contains(cols[$0])}
            guard positions.count<=1 else {throw Issue.unsupported}
            return positions.first
        }
        let month=try col(["年月","月份","统计月份","month"])
        let start=try col(["行程开始时间","出发时间","开始时间","起始时间","start_time","started_at"])
        let energy=try col(["总电耗","耗电量","行程耗电量","行程电耗","电耗","耗电","用电量","总耗电量","energy","energy_kwh"])
        let rate=try col(["平均动态百公里电耗","动态百公里电耗","平均电耗","百公里电耗","平均百公里电耗","dynamic","dynamic_kwh_100km"])
        let flag=try col(["partial","未满月"])
        guard start == nil || month == nil,
              let date=start ?? month,let km=try col(["里程","总里程","行驶里程","行程里程","行驶距离","距离","distance","distance_km"]),
              energy != nil || (start != nil && rate != nil) else {throw Issue.unsupported}
        return try lines.dropFirst().enumerated().map { i,line in
            let cells=try parse(line)
            let error=Issue.invalid(i+2)
            guard cells.count==cols.count,let stamp=dateKey(cells[date],trip:start != nil) else {throw error}
            func value(_ index:Int?)throws->Double? {
                guard let index,!cells[index].isEmpty,cells[index] != "--" else {return nil}
                guard let n=Double(cells[index]), n.isFinite else {throw error}
                return n
            }
            guard let distance=try value(km) else {throw error}
            let part=flag.map{cells[$0].lowercased()} ?? ""
            guard ["","0","1","false","true","是","否"].contains(part) else {throw error}
            let row=try Self(stamp,distance,value(energy),value(rate),partial:start==nil && (stamp==monthKey() || ["1","true","是"].contains(part)))
            guard row.valid else {throw error}
            return row
        }
    }
}

extension ReportRecord {
    func replacing(_ old:Self)->Self? {
        if self==old {return old}
        guard !trip, old.stamp==stamp, distance>=old.distance, (energy ?? 0)>=(old.energy ?? 0) else {return nil}
        var row=self
        let sameTotals=distance==old.distance && energy==old.energy
        if sameTotals && dynamic == nil {row.dynamic=old.dynamic}
        if let prior=old.detail {
            if row.detail == nil {
                // A summary alone cannot update the detailed totals of a growing month.
                guard sameTotals else {return nil}
                row.detail=prior
            } else if let days=prior.daily, !days.isEmpty {
                let incoming=row.detail?.daily ?? []
                // MonthDetail.valid rejects different entries for the same day.
                row.detail?.daily=days + incoming.filter{!days.contains($0)}
            }
        }
        return (old.partial || row==old) && row.valid ? row:nil
    }

    static func merged(existing:[Self], batch:[Self], removing:Bool=false)throws->[Self] {
        guard !batch.isEmpty else {throw Issue.conflict}
        var saved=Dictionary(existing.map{($0.stamp,$0)},uniquingKeysWith:{a,_ in a})
        guard saved.count==existing.count else {throw Issue.conflict}
        var changes=Set<String>()
        for row in Set(batch) {
            guard !row.stamp.isEmpty, changes.insert(row.stamp).inserted else {throw Issue.conflict}
            if removing {
                guard saved[row.stamp]==row else {throw Issue.conflict}
                saved[row.stamp]=nil
            } else {
                guard row.valid else {throw Issue.conflict}
                if let old=saved[row.stamp] {
                    guard let next=row.replacing(old) else {throw Issue.conflict}
                    saved[row.stamp]=next
                } else {saved[row.stamp]=row}
            }
        }
        return saved.values.sorted{$0.stamp<$1.stamp}
    }
}
