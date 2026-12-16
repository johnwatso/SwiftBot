import SwiftUI

struct OnboardingRootView: View {
    var body: some View {
        StandaloneSetupView()
            .padding(.horizontal, 36)
            .padding(.top, 32)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SwiftBotGlassBackground())
    }
}

#Preview {
    OnboardingRootView()
        .environmentObject(AppModel())
        .frame(width: 1040, height: 700)
}
