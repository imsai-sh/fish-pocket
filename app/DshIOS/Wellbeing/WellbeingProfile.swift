import Foundation

/// What the mainland edition asks before Bots can be used, with no app around it: which age group
/// the user is in, an emergency contact's mainland number, and the shape the account keeps them in
/// (`GET` and `PUT /v1/me/wellbeing`). `Wellbeing` holds them, and `WellbeingSync` takes them to and
/// from the account.
enum WellbeingProfile {
    /// The age, as it is asked and kept: the two lines the rules draw, nothing finer.
    enum AgeGroup: String, Codable, Equatable, CaseIterable {
        case adult, minor, under14

        var isMinor: Bool { self != .adult }
    }

    /// A mainland mobile number as the account keeps it, eleven digits starting with 1, from what
    /// was typed: spaces, dashes, brackets and a leading +86 or 86 are let go. Nil for anything else.
    static func mainlandPhone(_ typed: String) -> String? {
        var digits = typed.filter { !" -()\u{00A0}".contains($0) }
        if digits.hasPrefix("+86") { digits.removeFirst(3) } else if digits.hasPrefix("0086") { digits.removeFirst(4) }
        else if digits.hasPrefix("86"), digits.count == 13 { digits.removeFirst(2) }
        guard digits.count == 11, digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber),
              digits.hasPrefix("1"), let second = digits.dropFirst().first, ("3"..."9").contains(second) else { return nil }
        return digits
    }

    /// The name the contact goes by: what was typed, the number when nothing was, at most twenty
    /// characters as the account counts them (code points: an emoji of several is several).
    static func contactName(_ typed: String, phone: String) -> String {
        let name = typed.filter { !$0.unicodeScalars.contains { $0.properties.generalCategory == .control } }
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: (name.isEmpty ? phone : name).unicodeScalars.prefix(20))
        return String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: The account's copy

    struct Contact: Equatable {
        var name: String
        var phone: String
    }

    struct Minor: Codable, Equatable {
        var on: Bool
        var under14: Bool
        var dailyLimitMinutes: Int
    }

    /// What the account holds (`GET /v1/me/wellbeing`).
    struct Remote: Equatable {
        var age: AgeGroup?
        var contact: Contact?
        var minor: Minor?
        var crisisSms: Bool

        init(age: AgeGroup? = nil, contact: Contact? = nil, minor: Minor? = nil, crisisSms: Bool = false) {
            self.age = age
            self.contact = contact
            self.minor = minor
            self.crisisSms = crisisSms
        }

        init(_ json: JSON) {
            age = json["ageGroup"].string.flatMap(AgeGroup.init)
            if let name = json["contact"]["name"].string, let phone = json["contact"]["phone"].string {
                contact = Contact(name: name, phone: phone)
            }
            if let on = json["minor"]["on"].bool {
                minor = Minor(on: on, under14: json["minor"]["under14"].bool ?? false,
                              dailyLimitMinutes: json["minor"]["dailyLimitMinutes"].int ?? 60)
            }
            crisisSms = json["crisisSms"].bool ?? false
        }
    }

    /// What this phone holds, as far as the account is concerned.
    struct Local: Equatable {
        var age: AgeGroup?
        var contact: Contact?
        /// The account has had this contact: gone from there, it was removed on another phone.
        var contactShared = false
        /// Minor mode on here, with its limit; nil when off.
        var minor: Minor?
    }

    /// Which fields go up in a `PUT`: those this phone has and the account does not (or holds
    /// otherwise, for `changed`).
    struct Upload: Equatable {
        var age: AgeGroup?
        /// `.some(nil)`: the contact removed.
        var contact: Contact??
        /// `.some(nil)`: minor mode turned off.
        var minor: Minor??

        var isEmpty: Bool { age == nil && contact == nil && minor == nil }

        var json: JSON {
            var body: [String: JSON] = [:]
            if let age { body["ageGroup"] = .string(age.rawValue) }
            if let contact {
                body["contact"] = contact.map { ["name": .string($0.name), "phone": .string($0.phone)] } ?? .null
            }
            if let minor {
                if let minor {
                    body["minor"] = ["on": .bool(minor.on), "under14": .bool(minor.under14),
                                     "dailyLimitMinutes": .number(Double(minor.dailyLimitMinutes))]
                } else {
                    // Off as a value of its own, not a missing one.
                    body["minor"] = ["on": false, "under14": false, "dailyLimitMinutes": 0]
                }
            }
            return .object(body)
        }
    }

    /// What reading the account does: the account's age, contact and minor mode limits win (the user
    /// may have changed them on another phone), and what it lacks and this phone has goes up. Minor
    /// mode only ever comes on this way: on in the account, it holds here too (set up with the
    /// guardian where it is not on yet); on here and not in the account, it goes up, and so does the
    /// age it was set up for. Turning it off is the guardian's, on the phone it is on, with the passcode.
    struct Merge: Equatable {
        /// The values this phone takes on.
        var age: AgeGroup?
        var contact: Contact?
        /// Minor mode the account has on: its limit and age apply here, or it is set up here.
        var minor: Minor?
        var upload: Upload
    }

    static func merge(local: Local, remote: Remote) -> Merge {
        var upload = Upload()
        var age = remote.age ?? local.age
        if local.minor != nil, let here = local.age, here.isMinor, remote.age?.isMinor != true { age = here }
        if let age, age != remote.age { upload.age = age }
        var contact = remote.contact
        if contact == nil, let here = local.contact, !local.contactShared {
            contact = here
            upload.contact = .some(here)
        }
        let remoteOn = remote.minor.flatMap { $0.on ? $0 : nil }
        if remoteOn == nil, let minor = local.minor { upload.minor = .some(minor) }
        return Merge(age: age, contact: contact, minor: remoteOn, upload: upload)
    }

    // MARK: Usage

    /// A day's minutes for `POST /v1/me/usage`, the days this phone keeps (`Wellbeing` keeps eight,
    /// by the phone's own calendar). The account takes today in China and the thirty days before:
    /// a day past that (a phone further east, just after midnight) waits for the next report.
    static func usage(bot: [String: Double], call: [String: Double], now: Date = .now) -> JSON {
        let today = chinaDay(now)
        let oldest = chinaDay(now.addingTimeInterval(-30 * 24 * 60 * 60))
        let days = Set(bot.keys).union(call.keys).filter { $0 <= today && $0 >= oldest }.sorted()
        return ["days": .array(days.map { day in
            ["date": .string(day),
             "botMinutes": .number(Double(minutes(bot[day]))),
             "callMinutes": .number(Double(minutes(call[day])))]
        })]
    }

    private static func chinaDay(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.timeZone = TimeZone(identifier: "Asia/Shanghai")
        format.dateFormat = "yyyy-MM-dd"
        return format.string(from: date)
    }

    private static func minutes(_ seconds: Double?) -> Int {
        min(1440, max(0, Int(((seconds ?? 0) / 60).rounded())))
    }
}
