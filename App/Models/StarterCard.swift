import SwiftUI

struct StarterCard: View {
    @EnvironmentObject private var store: ModelStore
    @State private var mobile = false
    @State private var discard = false

    private var job: DownloadJob? { store.jobs.first { $0.id == StarterModel.plan.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Offline Studio", systemImage: "iphone")
                .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            Text(StarterModel.name).font(.title.bold())
            Text("Create illustrations and edit existing images on this iPhone. Setup downloads the model once from Hugging Face.")
            if let job, job.error == nil {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(job.stage).font(.headline)
                        Spacer()
                        if job.received == 0 || job.received == job.total {
                            ProgressView()
                        } else {
                            Text(job.fraction, format: .percent.precision(.fractionLength(0)))
                                .monospacedDigit()
                        }
                    }
                    ProgressView(value: job.fraction)
                    Text("\(Storage.format(job.received)) of \(Storage.format(job.total))")
                        .font(.caption).monospacedDigit()
                }
                if job.stage == "Connecting over Wi-Fi" {
                    Text("Waiting for unrestricted Wi-Fi. To use mobile data, pause first.")
                        .font(.footnote)
                }
                Button("Pause setup") { store.cancel(job.id) }
                    .buttonStyle(.bordered).disabled(job.stage == "Pausing…")
            } else {
                if let error = job?.error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                if store.partialBytes > 0 {
                    Text("\(Storage.format(store.partialBytes)) downloaded").font(.subheadline)
                }
                Button {
                    store.installStarter()
                } label: {
                    Text(store.partialBytes == StarterModel.bytes ? "Finish setup" :
                         store.partialBytes > 0 ? "Resume on Wi-Fi" : "Download on Wi-Fi")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                if store.partialBytes < StarterModel.bytes {
                    Button("Allow mobile data for this download") { mobile = true }
                        .buttonStyle(.borderless)
                        .confirmationDialog("Use up to 3.58 GB of mobile data?", isPresented: $mobile) {
                            Button("Allow mobile data") { store.installStarter(allowMobile: true) }
                        }
                }
                if store.partialBytes > 0 {
                    Button("Remove unfinished download", role: .destructive) { discard = true }
                        .buttonStyle(.borderless)
                        .confirmationDialog("Remove the downloaded data?", isPresented: $discard) {
                            Button("Remove", role: .destructive) { store.discardPartial() }
                        }
                }
            }
            Divider()
            Text("3.58 GB download · Allow 6.3 GB free for setup. Keep the app open. Interrupted downloads can resume.")
                .font(.footnote).foregroundStyle(.secondary)
            Link("Model details and licence ↗", destination: StarterModel.card)
                .font(.footnote).buttonStyle(.borderless)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
