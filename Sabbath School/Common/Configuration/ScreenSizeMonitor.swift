/*
 * Copyright (c) 2024 Adventech <info@adventech.io>
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
 * THE SOFTWARE.
 */

import SwiftUI

final class ScreenSizeMonitor: ObservableObject {
    @Published private(set) var screenSize = UIScreen.main.bounds.size

    @Published var horizontalInsets = EdgeInsets()

    var artworkWidth: CGFloat {
        screenSize.width + horizontalInsets.leading + horizontalInsets.trailing
    }

    func updateAppSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0, size != screenSize else { return }
        screenSize = size
    }
}

// Each window owns its measurements. Keyboard presentation must not resize covers.
struct WindowSizeModifier: ViewModifier {
    @StateObject private var monitor = ScreenSizeMonitor()

    func body(content: Content) -> some View {
        content
            .environmentObject(monitor)
            .background {
                Color.clear
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                        monitor.updateAppSize(size)
                    }
                    .onGeometryChange(for: EdgeInsets.self) { proxy in
                        let insets = proxy.safeAreaInsets
                        return EdgeInsets(top: 0, leading: insets.leading, bottom: 0, trailing: insets.trailing)
                    } action: { insets in
                        monitor.horizontalInsets = insets
                    }
                    .ignoresSafeArea(.all, edges: .vertical)
            }
    }
}
