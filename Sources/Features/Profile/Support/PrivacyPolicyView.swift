import SwiftUI

struct PrivacyPolicyView: View {
    private let policyDocument = AppPolicy.privacyPolicyDocument()

    private var policyTitle: String {
        AppLocalization.string("privacy.policy.title")
    }

    private var lastUpdatedText: String {
        String(
            format: AppLocalization.string("privacy.policy.lastUpdated.format"),
            locale: .current,
            policyDocument.lastUpdatedDisplay
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(policyTitle).font(.title.bold())

                Text(lastUpdatedText)

                Text(policyDocument.body)
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            .padding()
        }
        .navigationTitle(policyTitle)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ThirdPartyNoticesView: View {
    var body: some View {
        List {
            Section {
                Text(AppLocalization.string("third_party.notices.intro"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("acadrust 0.6.8 (MPL-2.0)") {
                VStack(alignment: .leading, spacing: 6) {
                    Text(AppLocalization.string("third_party.notices.acadrust.desc"))
                        .font(.subheadline)
                    Text("License: Mozilla Public License Version 2.0 (MPL-2.0)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Source: https://github.com/hakanaktt/acadrust")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(AppLocalization.string("third_party.notices.acadrust.mpl_source_note"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Includes code ported from ACadSharp (Copyright (c) 2021 Albert Domenech, MIT License).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }

            Section("GRDB.swift 7.11.1 (MIT)") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Copyright (C) 2015-2025 Gwendal Roué — MIT License")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Source: https://github.com/groue/GRDB.swift/tree/v7.11.1")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }

            Section("ZIPFoundation 0.9.20 (MIT)") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Copyright (c) 2017-2025 Thomas Zoechling — MIT License")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Source: https://github.com/weichsel/ZIPFoundation/tree/0.9.20")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        }
        .navigationTitle(AppLocalization.string("开源组件声明"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
