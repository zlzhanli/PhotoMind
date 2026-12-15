import PhotoDataKit
import PhotoLibraryKit
import SwiftUI

@main
struct PhotoMindApp: App {
    private let stores: Result<AppStores, Error>

    init() {
        stores = Result { try AppStores() }
    }

    var body: some Scene {
        WindowGroup {
            switch stores {
            case .success(let stores):
                ReviewCenterView(
                    context: stores.metadata.mainContext,
                    onScan: {
                        try await ExactDuplicateIndexer(context: stores.metadata.mainContext).run()
                    },
                    onVisualAnalysis: {
                        try await VisualAnalysisIndexer(context: stores.metadata.mainContext, deviceLocalContainer: stores.deviceLocal).run()
                    }
                )
                .modelContainer(stores.metadata)
                .environment(\.deviceLocalContainer, stores.deviceLocal)
                .environment(\.syncContainer, stores.sync)
                .environment(\.syncAvailabilityMessage, stores.syncAvailabilityMessage)
            case .failure(let error):
                Text("本地数据库打不开：\(error.localizedDescription)")
                    .padding()
            }
        }
        .defaultSize(width: 960, height: 640)
    }
}
