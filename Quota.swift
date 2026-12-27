import SwiftUI
import AppKit

struct Limits:Codable,Equatable {
    var codex=20
    var agy=0
    var dsTokens=0
    static let key="quota.preferences.v1"
    static func read()->Self {
        guard let raw=defaults.data(forKey:key) else{return Self()}
        if let value=try? JSONDecoder().decode(Self.self,from:raw) {return value}
        NSLog("Nixia: quota preferences unreadable, using defaults")
        return Self()
    }
    func save(){
        if let raw=try? JSONEncoder().encode(self){defaults.set(raw,forKey:Self.key)}
        else{NSLog("Nixia: quota preferences save failed")}
    }
}

struct Account {
    let data:Info
    var loading:Bool {data["loading"] as? Bool ?? false}
    var error:String? {data["error"] as? String}
    var stamp:Double {((data["stamp"] as? NSNumber)?.doubleValue ?? 0)/1000}
    var current:Bool {stamp>0 && Date().timeIntervalSince1970-stamp < 360 && error==nil}
    var status:String {
        if loading{return "查询中…"}
        let date=Date(timeIntervalSince1970:stamp)
        let time=stamp>0 ? date.formatted(date:Calendar.current.isDateInToday(date) ? .omitted:.numeric,time:.shortened):""
        if let error{return stamp>0 ? "失败 · 上次 "+time:error}
        if stamp==0{return "未查询"}
        return (current ? "":"上次 ")+time
    }
    func value(_ key:String)->Double {
        let window=data[key] as? Info
        if let ms=window?["until"] as? Double,ms>0,ms<=Date().timeIntervalSince1970*1000 {return -1}
        return (window?["value"] as? NSNumber)?.doubleValue ?? -1
    }
    func reset(_ key:String)->String {
        guard let window=data[key] as? Info else{return "—"}
        if let ms=window["until"] as? Double,ms>0,ms<=Date().timeIntervalSince1970*1000 {return "待刷新"}
        return (window["reset"] as? String ?? "—").replacingOccurrences(of:" 后重置",with:" 后")
            .replacingOccurrences(of:"d",with:"天").replacingOccurrences(of:"h",with:"时").replacingOccurrences(of:"m",with:"分")
    }
    var balances:[[String:Any]]{data["balances"] as? [Info] ?? []}
    var available:Bool?{data["available"] as? Bool}
    func money(_ row:Info,_ field:String)->String{
        guard let s=row[field] as? String,let decimal=Decimal(string:s,locale:Locale(identifier:"en_US_POSIX")) else{return "—"}
        let unit=row["currency"] as? String == "CNY" ? "¥":"$"
        let number=NSDecimalNumber(decimal:decimal).doubleValue
        if number>0 && number<0.01{return "<"+unit+"0.01"}
        return unit+String(format:"%.2f",number)
    }
}

extension Model {
    func account(_ key:String)->Account{Account(data:(info["accounts"] as? Info)?[key] as? Info ?? [:])}
    var dsToday:Info{info["dsToday"] as? Info ?? [:]}
    func dsNumber(_ key:String)->Int{(dsToday[key] as? NSNumber)?.intValue ?? 0}
    var balanceSummary:String{
        let ds=account("ds")
        if ds.loading{return "正在查询余额"}
        if ds.available==false && ds.current{return "账户不可用"}
        if ds.stamp>0{return ds.current ? "余额已同步":"余额待刷新"}
        return ds.error ?? str("ds")
    }
    func guardReason(_ runner:Runner)->String?{
        switch runner{
        case .brain:return guardReason(.acp) ?? guardReason(.deepseek)
        case .codex:
            if stale || n("left")<0 {return "等待 Codex 额度刷新"}
            if n("weekly")==0{return "Codex 本周额度已用完"}
            if n("left")<=Double(limits.codex){return "Codex 低额度保护中"}
        case .acp:
            let a=account("gemini")
            if limits.agy>0 && (!a.current || a.value("five")<0 || a.value("week")<0){return "请先刷新 AGY 额度"}
            if a.current && ["five","week"].contains(where:{a.value($0)>=0 && a.value($0)<=Double(limits.agy)}){return "AGY 接力额度保护中"}
        case .deepseek:
            let ds=account("ds")
            if ds.current && ds.available==false{return "DeepSeek 账户不可用"}
            if limits.dsTokens>0 {
                if stale || dsToday.isEmpty || dsToday["error"] != nil{return "等待用量统计刷新"}
                if dsNumber("total")>=limits.dsTokens{return "今日 Token 保护中"}
            }
        case .dsh:
            let d=info["dsh"] as? Info ?? [:]
            if d["installed"] as? Bool == false{return "未找到本机 DSH"}
            if let balance=d["balance"] as? NSNumber,balance.doubleValue<=0,Date().timeIntervalSince1970-Account(data:d).stamp<300{return "DSH 近期余额不足"}
        case .agy:break // 仅拉起本机桌面程序，不涉及受管 API 额度扣费
        }
        return nil
    }
    var askGuard:String? {
        switch channel {
        case .smart,.deepseek:return guardReason(.deepseek)
        case .codex:return guardReason(.codex)
        case .agy:return nil
        }
    }
}

extension Pet {
    func syncLimits(){
        if let raw=try? JSONEncoder().encode(m.limits){requestQuota("limits "+String(decoding:raw,as:UTF8.self))}
    }
    func requestQuota(_ command:String="auto all"){
        guard !exiting,monitor?.isRunning==true,let pipe=input else{return}
        try? pipe.fileHandleForWriting.write(contentsOf:Data((command+"\n").utf8))
    }
    func openUsage(){m.tab=1;showBoard()}
}

private struct QuotaPair:View {
    let title:String
    let record:Account
    let floor:Int
    func cell(_ name:String,_ key:String)->some View{
        let amount=record.value(key)
        let tint:Color=amount<0 ? quiet:amount<=Double(floor) ? .red:meter(amount)
        return VStack(alignment:.leading,spacing:3){
            HStack{
                Text(name).font(.system(size:11.5)).foregroundStyle(quiet)
                Spacer()
                Text(pct(amount)).monospacedDigit().font(.system(size:14,weight:.semibold)).foregroundStyle(tint)
            }
            GeometryReader{g in
                Capsule().fill(oatColor(0xf0e5d7))
                Capsule().fill(tint).frame(width:g.size.width*max(0,min(100,amount))/100)
            }.frame(height:4)
            Text(record.reset(key)).font(.system(size:10.5)).foregroundStyle(quiet).lineLimit(1)
        }
    }
    var body:some View{
        VStack(spacing:6){
            HStack(spacing:6){
                Text(title).fontWeight(.semibold)
                Spacer()
                Text(record.status).font(.system(size:11)).foregroundStyle(record.error==nil ? quiet:rust).help(record.error ?? record.status)
            }
            HStack(spacing:22){cell("5 小时","five");cell("每周","week")}
        }.padding(.horizontal,11).padding(.vertical,8)
        .background(.white.opacity(0.8),in:RoundedRectangle(cornerRadius:12))
    }
}

struct QuotaPage:View {
    @ObservedObject var m:Model
    @State private var tab:Int
    init(m:Model,tab:Int=0){self.m=m;self._tab=State(initialValue:tab)}
    @AppStorage("maskBalance") private var masked=false
    var codex:Account{m.account("codex")}
    var agy:Account{m.account("gemini")}
    var ds:Account{m.account("ds")}
    var busy:Bool{codex.loading || agy.loading || ds.loading}
    var harness:some View{
        let status=m.info["dsh"] as? Info ?? [:]
        let format={ (key:String)->String in
            guard let x=status[key] as? NSNumber else{return "—"}
            if masked{return "••••"}
            return ds.money(["currency":status["currency"] as? String ?? "CNY","amount":x.stringValue],"amount")
        }
        let stamp=Account(data:status)
        return VStack(spacing:5){
            HStack{
                Text("DSH · 桌面记录").fontWeight(.semibold)
                Spacer()
                Text(stamp.stamp>0 ? stamp.status:"暂无本地记录").font(.caption).foregroundStyle(quiet)
            }
            HStack{
                Text("余额 "+format("balance"));Spacer();Text("今日用量 "+format("today"))
            }.monospacedDigit().font(.system(size:12))
        }.padding(.horizontal,11).padding(.vertical,8).background(.white.opacity(0.8),in:RoundedRectangle(cornerRadius:12))
    }
    var total:some View{
        VStack(spacing:7){
            QuotaPair(title:codex.data["source"] as? String == "会话" ? "Codex · 会话记录":"Codex · 账户",record:codex,floor:m.limits.codex)
            QuotaPair(title:"AGY · Gemini 共享",record:agy,floor:m.limits.agy)
            VStack(alignment:.leading,spacing:6){
                HStack(spacing:8){
                    Text("DeepSeek API").fontWeight(.semibold)
                    Button{masked.toggle()}label:{Image(systemName:masked ? "eye.slash":"eye").foregroundStyle(quiet)}.help("显示或隐藏余额")
                    Spacer()
                    Text(ds.status).font(.system(size:11)).foregroundStyle(ds.error==nil ? quiet:rust).help(ds.error ?? ds.status)
                }
                if ds.balances.isEmpty{
                    Text(ds.loading ? "正在读取账户余额…":ds.error ?? "点击刷新，查询账户余额").foregroundStyle(quiet).font(.caption)
                }else{
                    ForEach(Array(ds.balances.enumerated()),id:\.offset){_,row in
                        HStack(spacing:4){
                            Text(masked ? "••••":ds.money(row,"total")).font(.system(size:17,weight:.semibold)).foregroundStyle(ds.available==false ? rust:sage)
                            Spacer()
                            if !masked{
                                Text("充值 "+ds.money(row,"paid")+"  ·  赠送 "+ds.money(row,"grant")).font(.caption).foregroundStyle(quiet)
                            }
                        }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                    }
                }
                if ds.available==false {Text("账户当前不可用").font(.caption).foregroundStyle(rust)}
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,11).padding(.vertical,8)
            .background(.white.opacity(0.8),in:RoundedRectangle(cornerRadius:12))
            harness
            HStack{
                Text("DSH 和 API 可能共用余额，金额不相加。").font(.system(size:10.5)).foregroundStyle(quiet)
                Spacer()
            }
        }
    }
    func detail(_ label:String,_ value:String)->some View{
        HStack{Text(label);Spacer();Text(value).foregroundStyle(quiet).monospacedDigit()}.font(.system(size:12))
    }
    var stats:some View{
        VStack(alignment:.leading,spacing:7){
            detail("Codex · 近 18 周","每日 Token")
            Heatmap(data:m.info["history"] as? [Double] ?? [])
            detail("今日 / 7 天 / 30 天",m.str("today")+" / "+m.str("week")+" / "+m.str("month"))
            detail("最近会话缓存命中",pct(m.n("hit")))
            Divider()
            HStack{Text("DeepSeek · 今日 API").fontWeight(.semibold);Spacer();Text("\(m.dsNumber("calls")) 次").foregroundStyle(quiet)}
            if m.dsToday["error"] != nil || m.dsToday.isEmpty {Text("未读到本地统计").font(.caption)}
            else {
                detail("输入 / 输出","\(m.dsNumber("input")) / \(m.dsNumber("output"))")
                detail("合计 Token",m.dsNumber("total").formatted())
                detail("快聊 / 推荐 / 接力 / Brain","\(m.dsNumber("chat")) / \(m.dsNumber("recommend")) / \(m.dsNumber("relay")) / \(m.dsNumber("brain"))")
                if m.dsToday["writeFailed"] as? Bool == true {
                    Text("今日部分用量未能写入，合计可能偏低。").font(.caption).foregroundStyle(rust)
                }
                Text(m.dsNumber("missing")>0 ? "有 \(m.dsNumber("missing")) 次未返回 Token，合计可能偏低。":"只统计本机收到的 API 用量，按本地日期归零。").font(.system(size:11)).foregroundStyle(quiet)
            }
        }
    }
    func reserve(_ title:String,_ value:Binding<Int>,_ choices:[Int])->some View{
        HStack{
            Text(title);Spacer()
            Picker(title,selection:value){
                ForEach(choices,id:\.self){v in Text(v==0 ? "用尽时":"剩余 ≤ \(v)%").tag(v)}
            }.labelsHidden().frame(width:136)
        }
    }
    var protection:some View{
        VStack(alignment:.leading,spacing:10){
            Text("达到阈值后弹出越过保护确认").fontWeight(.semibold)
            reserve("Codex · 5 小时",$m.limits.codex,[20,25,30,40,50])
            reserve("AGY 接力 · 任一窗口",$m.limits.agy,[0,5,10,15,20,30])
            HStack{
                Text("DeepSeek · 每日")
                Spacer()
                Picker("Token 提醒线",selection:$m.limits.dsTokens){
                    ForEach([0,10000,50000,100000,500000,1000000],id:\.self){n in Text(n==0 ? "不限":n.formatted()+" Token").tag(n)}
                }.labelsHidden().frame(width:152)
            }
            Divider()
            Text("触发保护时仍可确认越过并继续发送；后台自动队列会按保护线暂停。AGY 桌面程序不受接力限制。").font(.caption).foregroundStyle(quiet)
            Text("官方 API 统计仅含本公开版，不含 DSH。最后一笔或并发请求可能超出限额。").font(.caption).foregroundStyle(quiet)
            Button("恢复默认设置"){m.limits=Limits()}.foregroundStyle(rust).font(.caption)
        }.onChange(of:m.limits){_,newValue in newValue.save();pet.syncLimits()}
    }
    var body:some View{
        VStack(spacing:10){
            HStack(spacing:10){
                Picker("用量分类",selection:$tab){
                    Text("总览").tag(0);Text("统计").tag(1);Text("保护").tag(2)
                }.labelsHidden().pickerStyle(.segmented)
                Button{pet.requestQuota("refresh all")}label:{
                    Image(systemName:"arrow.clockwise").frame(width:24,height:22).foregroundStyle(rust)
                }.disabled(busy).help(busy ? "正在更新":"刷新三家额度，10 秒内不会重复请求")
            }
            ScrollView {
                Group{if tab==0 {total}else if tab==1{stats}else{protection}}
                    .frame(maxWidth:.infinity,alignment:.topLeading)
            }
        }
    }
}
