import Foundation

let cases: [(String?, CloudServiceAvailability)] = [
    ("CHN", .mainlandChina), ("CN", .mainlandChina), ("chn", .mainlandChina),
    (" cn\n", .mainlandChina), (" CHN ", .mainlandChina),
    (nil, .unknown), ("", .unknown), (" \n", .unknown),
    ("US", .unknown), ("CN-X", .unknown), ("123", .unknown),
    ("CHＮ", .unknown), ("UNKNOWN", .unknown),
    ("USA", .available), ("GBR", .available), ("JPN", .available),
    ("HKG", .available), ("MAC", .available), ("TWN", .available)
]
for (code, expected) in cases {
    let actual = CloudServiceAvailability.storefront(code)
    precondition(actual == expected, "Unexpected availability for \(code ?? "nil"): \(actual)")
}
print("Passed \(cases.count) cloud service region policy cases.")
