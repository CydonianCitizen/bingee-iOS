import SwiftUI

struct MediaDetailView: View {
    let item: MediaItem

    var body: some View {
        Form {
            Section {
                LabeledContent("Title", value: item.title)
                if let releaseYear = item.releaseYear {
                    LabeledContent("Year", value: String(releaseYear))
                }
                if let rating = item.personalRating {
                    LabeledContent("Rating", value: "\(rating)/10")
                }
            }
        }
        .navigationTitle(item.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
