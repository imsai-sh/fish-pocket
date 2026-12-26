import Foundation

/// What the mainland edition asks before Bots (`WellbeingProfile`): the age groups, a mainland
/// mobile number as typed, and how this phone and the account settle what each holds.
@main
enum WellbeingProfileTests {
    static func main() {
        // 2026-12-18 in China.
        let now = Date(timeIntervalSince1970: 1_797_566_400)

        // The groups by the names the account keeps them under.
        precondition(WellbeingProfile.AgeGroup.allCases.map(\.rawValue) == ["adult", "minor", "under14"])
        precondition(!WellbeingProfile.AgeGroup.adult.isMinor && WellbeingProfile.AgeGroup.minor.isMinor && WellbeingProfile.AgeGroup.under14.isMinor)

        // Numbers as typed.
        precondition(WellbeingProfile.mainlandPhone("13800138000") == "13800138000")
        precondition(WellbeingProfile.mainlandPhone("138 0013 8000") == "13800138000")
        precondition(WellbeingProfile.mainlandPhone("138-0013-8000") == "13800138000")
        precondition(WellbeingProfile.mainlandPhone("+86 138 0013 8000") == "13800138000")
        precondition(WellbeingProfile.mainlandPhone("8613800138000") == "13800138000")
        precondition(WellbeingProfile.mainlandPhone("0086 13800138000") == "13800138000")
        precondition(WellbeingProfile.mainlandPhone("12800138000") == nil)
        precondition(WellbeingProfile.mainlandPhone("1380013800") == nil)
        precondition(WellbeingProfile.mainlandPhone("138001380001") == nil)
        precondition(WellbeingProfile.mainlandPhone("010-12345678") == nil)
        precondition(WellbeingProfile.mainlandPhone("１３８００１３８０００") == nil)
        precondition(WellbeingProfile.mainlandPhone("") == nil)
        precondition(WellbeingProfile.contactName("  妈妈 ", phone: "13800138000") == "妈妈")
        precondition(WellbeingProfile.contactName("", phone: "13800138000") == "13800138000")
        precondition(WellbeingProfile.contactName(String(repeating: "长", count: 30), phone: "1").count == 20)
        // Twenty as the account counts: code points.
        precondition(WellbeingProfile.contactName(String(repeating: "👨‍👩‍👧", count: 10), phone: "1").unicodeScalars.count <= 20)
        precondition(WellbeingProfile.contactName("妈\u{0007}妈", phone: "1") == "妈妈")

        // The account's reply.
        let remote = WellbeingProfile.Remote(try! JSON.parse(Data("""
        {"ageGroup":"adult","contact":{"name":"妈妈","phone":"13800138000"},
         "minor":{"on":true,"under14":false,"dailyLimitMinutes":90},"crisisSms":true}
        """.utf8)))
        precondition(remote.age == .adult && remote.contact?.phone == "13800138000")
        precondition(remote.minor == .init(on: true, under14: false, dailyLimitMinutes: 90) && remote.crisisSms)
        let empty = WellbeingProfile.Remote(try! JSON.parse(Data(#"{"ageGroup":null,"contact":null,"minor":null,"crisisSms":false}"#.utf8)))
        precondition(empty == .init())
        // A group this version does not know is as none given.
        precondition(WellbeingProfile.Remote(try! JSON.parse(Data(#"{"ageGroup":"elder"}"#.utf8))).age == nil)

        // An account with nothing yet takes what this phone has.
        let contact = WellbeingProfile.Contact(name: "妈妈", phone: "13800138000")
        let minor = WellbeingProfile.Minor(on: true, under14: true, dailyLimitMinutes: 60)
        let first = WellbeingProfile.merge(local: .init(age: .under14, contact: contact, minor: minor), remote: empty)
        precondition(first.age == .under14 && first.contact == contact && first.minor == nil)
        precondition(first.upload == .init(age: .under14, contact: .some(contact), minor: .some(minor)))
        // A grown-up without a contact: the age alone, and no word of a contact.
        let bare = WellbeingProfile.merge(local: .init(age: .adult), remote: empty)
        precondition(bare.upload == .init(age: .adult) && bare.contact == nil && bare.upload.json["minor"].isNull)

        // The account's values win; nothing goes up that it has.
        let other = WellbeingProfile.Contact(name: "爸爸", phone: "13900139000")
        let read = WellbeingProfile.merge(local: .init(age: .adult, contact: other), remote: .init(age: .minor, contact: contact))
        precondition(read.age == .minor && read.contact == contact && read.upload.isEmpty && read.minor == nil)

        // A contact the account had and has no more was removed on another phone; one it never had goes up.
        let removed = WellbeingProfile.merge(local: .init(age: .adult, contact: contact, contactShared: true), remote: .init(age: .adult))
        precondition(removed.contact == nil && removed.upload.isEmpty)
        let new = WellbeingProfile.merge(local: .init(age: .adult, contact: contact), remote: .init(age: .adult))
        precondition(new.contact == contact && new.upload == .init(contact: .some(contact)))

        // Minor mode on in the account holds here, with its limit; on here only, it goes up; the
        // account's off never turns it off here.
        let held = WellbeingProfile.merge(local: .init(age: .minor, contact: contact),
                                          remote: .init(age: .minor, contact: contact, minor: .init(on: true, under14: false, dailyLimitMinutes: 90)))
        precondition(held.minor?.dailyLimitMinutes == 90 && held.upload.isEmpty)
        let kept = WellbeingProfile.merge(local: .init(age: .minor, contact: contact, minor: minor),
                                          remote: .init(age: .minor, contact: contact, minor: .init(on: false, under14: false, dailyLimitMinutes: 0)))
        precondition(kept.minor == nil && kept.upload.minor == .some(minor))
        // With minor mode on here, an account that says grown-up does not make the user one.
        let younger = WellbeingProfile.merge(local: .init(age: .minor, contact: contact, minor: minor), remote: .init(age: .adult, contact: contact))
        precondition(younger.age == .minor && younger.upload.age == .minor && younger.upload.minor == .some(minor))

        // What goes up.
        let body = WellbeingProfile.Upload(age: .adult, contact: .some(contact), minor: .some(nil)).json
        precondition(body["ageGroup"].string == "adult" && body["contact"]["phone"].string == "13800138000")
        precondition(body["minor"]["on"].bool == false)
        // A contact removed is a null of its own; one not spoken of is not there at all.
        precondition(WellbeingProfile.Upload(contact: .some(nil)).json.object.keys.contains("contact"))
        precondition(!WellbeingProfile.Upload(age: .adult).json.object.keys.contains("contact"))
        precondition(!WellbeingProfile.Upload(contact: .some(contact)).json.object.keys.contains("ageGroup"))

        // The days' minutes, rounded and capped.
        let usage = WellbeingProfile.usage(bot: ["2026-12-17": 3_000, "2026-12-18": 90_000, "2026-12-19": 60, "2026-11-01": 60],
                                           call: ["2026-12-18": 89], now: now)
        let days = usage["days"].array
        precondition(days.count == 2 && days[0]["date"].string == "2026-12-17")
        precondition(days[0]["botMinutes"].int == 50 && days[0]["callMinutes"].int == 0)
        precondition(days[1]["botMinutes"].int == 1440 && days[1]["callMinutes"].int == 1)

        print("ages, numbers, the account's copy and the days' minutes passed")
    }
}
