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
import PSPDFKit
import PSPDFKitUI
import SwiftAudioEx
import NukeUI

extension EnvironmentValues {
    var hasVerticalToolbar: Bool {
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) { return toolbarVerticalEdge != nil }
        #endif
        return false
    }
}

struct DocumentView: View {
    @Environment(\.hasVerticalToolbar) private var hasVerticalToolbar
    var documentIndex: String
    var segmentName: String? = nil
    
    @State var showThemeAux = false
    @State var showVideoAux = false
    @State var showAudioAux = false
    @State private var controlFrame: CGRect?
    
    @StateObject var resourceViewModel: ResourceViewModel = ResourceViewModel()
    @StateObject var viewModel: DocumentViewModel = DocumentViewModel()
    @StateObject var documentViewOperator: DocumentViewOperator = DocumentViewOperator()

    @EnvironmentObject var themeManager: ThemeManager
    @EnvironmentObject var screenSizeMonitor: ScreenSizeMonitor
    @EnvironmentObject var audioPlayback: AudioPlayback
    
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.presentationMode) var presentationMode: Binding<PresentationMode>
    
    @State var ready: Bool = false
    
    enum MenuItemIdentifier: String, Hashable {
        case share
        case originalPDF
        case readingOptions
    }
    
    var menuItems: [MenuItemIdentifier] = [.share, .originalPDF, .readingOptions]
    
    var btnBack: some View {
        Button(action: {
            self.presentationMode.wrappedValue.dismiss()
        }) {
            if #available(iOS 26.0, *) {
                Image(systemName: "chevron.backward")
                    .imageScale(.medium)
            } else {
                Image(systemName:
                        documentViewOperator.shouldShowCovers() && !documentViewOperator.shouldShowNavigationBar
                        ? "arrow.backward.circle.fill"
                        : "arrow.backward")

                .if (documentViewOperator.shouldShowCovers() && !documentViewOperator.shouldShowNavigationBar) { view in
                    view.resizable().frame(width: 30, height: 30)

                }
                .symbolRenderingMode(documentViewOperator.shouldShowCovers() && !documentViewOperator.shouldShowNavigationBar ? .multicolor : .monochrome)
                .foregroundColor(documentViewOperator.shouldShowNavigationBar
                                 ? themeManager.getToolbarColor()
                                 : (documentViewOperator.shouldShowCovers()
                                    ? .black.opacity(0.4)
                                    : themeManager.getTextColor()))
                .aspectRatio(contentMode: .fit)
                .id(documentViewOperator.shouldShowNavigationBar)
                .transition(.opacity.animation(.easeInOut))
            }
        }
    }

    var isActiveTabPDF: Binding<Bool> {
        Binding<Bool>(
            get: {
                if let segments = viewModel.document?.segments {
                    return segments[documentViewOperator.activeTab].type == .pdf
                }
                return false
            },
            set: { _ in }
        )
    }
    
    private var floatingControls: some View {
        let available = controlFrame?.width ?? screenSizeMonitor.screenSize.width
        let margin = AppStyle.Segment.Spacing.horizontalPaddingHeader(available)
        let width = max(0, available - 2 * margin)

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                miniPlayerView(width: width)
                miniHiddenSegment(width: width)
            }
            .modifier(FloatingControlGroup())
            .padding(.vertical, 20)
            .padding(.horizontal, margin)
        }
        .frame(width: available)
        .padding(.leading, controlFrame?.minX ?? 0)
        .offset(y: controlFrame?.minY ?? 0)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGRect.self) { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)
            #if compiler(>=6.4)
            if #available(iOS 27.1, *) {
                let regions = proxy.reservedRegions(kind: .division) + proxy.reservedRegions(kind: .occlusion)
                return Self.controlsFrame(in: bounds, avoiding: regions.map(\.frame))
            }
            #endif
            return bounds
        } action: { frame in
            controlFrame = frame
        }
    }

    // Move above a horizontal fold, then keep controls in the widest clear span.
    private static func controlsFrame(in bounds: CGRect, avoiding regions: [CGRect]) -> CGRect {
        var row = bounds
        for region in regions.sorted(by: { $0.minY > $1.minY }) where
            region.minX <= bounds.minX && region.maxX >= bounds.maxX && row.intersects(region) {
            row.origin.y = region.minY - row.height
        }

        let obstacles = regions.map { row.intersection($0) }
            .filter { !$0.isEmpty }.sorted { $0.minX < $1.minX }
        var start = row.minX
        var best = CGRect.zero
        for obstacle in obstacles + [CGRect(x: row.maxX, y: row.minY, width: 0, height: row.height)] {
            if obstacle.minX - start > best.width {
                best = CGRect(x: start, y: row.minY, width: obstacle.minX - start, height: row.height)
            }
            start = max(start, obstacle.maxX)
        }
        return best.isEmpty ? row : best
    }

    var body: some View {
        Group {
            if resourceViewModel.fontsDownloaded {
                if let resource = resourceViewModel.resource,
                   let document = viewModel.document,
                   let segments = viewModel.document?.segments, ready {
                    ZStack(alignment: .bottom) {
                        ScrollView(.init()) {
                            pagerView(resource, document, segments)
                                .environment(\.dismissAction, {
                                    presentationMode.wrappedValue.dismiss()
                                })
                        }
                        .ignoresSafeArea(.container, edges: .horizontal)

                        floatingControls
                            .padding(.bottom, documentViewOperator.tabBarHeight)
                    }
                }
            } else {
                DocumentLoadingView()
            }
        }
        .edgesIgnoringSafeArea(.top)
        .edgesIgnoringSafeArea(.bottom)
        .task {
            if viewModel.document != nil { return }
            
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            await setup()
        }
        .onChange(of: documentViewOperator.activeTab) { newValue in
            documentViewOperator.revealDayPicker = false
            documentViewOperator.setShowTabBar(documentViewOperator.shouldShowTabBar(), tab: newValue, force: true)
            documentViewOperator.setShowNavigationBar(documentViewOperator.shouldShowNavigationBar, tab: newValue)
        }
        .onChange(of: documentViewOperator.hiddenSegmentIterator) { _ in
            if let hiddenSegmentID = documentViewOperator.hiddenSegmentID, !hiddenSegmentID.isEmpty {
                Task {
                    await viewModel.retrieveSegment(segmentIndex: hiddenSegmentID, completion: { segment in
                        documentViewOperator.hiddenSegment = segment
                    })
                }
                
                documentViewOperator.shouldShowHiddenSegment = true
            }
        }
        .sheet(isPresented: $showAudioAux) {
            AudioAuxiliaryView(
                audio: viewModel.audioAuxiliary ?? [],
                documentIndex: viewModel.document?.id ?? "",
                segmentIndex: viewModel.document?.segments?[documentViewOperator.activeTab].id ?? ""
            )
        }
        .sheet(isPresented: $showVideoAux) {
            VideoAuxiliaryView(
                videos: viewModel.videoAuxiliary ?? [],
                targetIndex: viewModel.document?.id ?? ""
            )
            .presentationDetents([.large])
        }
        .toolbar {
            ToolbarItem(placement: .navigation) { btnBack }
            toolbarView()
        }
        .environmentObject(viewModel)
        .environmentObject(resourceViewModel)
        .toolbarBackground(!hasVerticalToolbar && documentViewOperator.shouldShowNavigationBar ? .visible : .hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .navigationBarHidden(false)
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(hasVerticalToolbar ? "" : documentViewOperator.navigationBarTitle)
        .toolbar {
            if !hasVerticalToolbar, showsDayPicker {
                ToolbarItem(placement: .principal) { dayPicker }
            }
        }
        .overlay(alignment: .top) {
            // A horizontal principal item alongside the vertical bar can loop UIKit scroll-edge layout.
            if hasVerticalToolbar, showsDayPicker, documentViewOperator.revealDayPicker, #available(iOS 27.1, *) {
                GeometryReader { proxy in
                    dayPicker
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .glassEffect()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8 + max(0, -proxy.frame(in: .global).minY))
                }
            }
        }
        .safeAreaInset(edge: .top) {
            if documentViewOperator.showSegmentChips {
                segmentChipsView()
            }
        }
        .onChange(of: colorScheme) { newColorScheme in
            themeManager.setTheme(to: themeManager.currentTheme)
        }
        .onAppear {
            themeManager.setTheme(to: themeManager.currentTheme)
        }
        .sheet(isPresented: $documentViewOperator.shouldShowHiddenSegment) {
            ZStack(alignment: .top) {
                hiddenSegment
                
                HStack {
                    Button (action: {
                        documentViewOperator.shouldShowHiddenSegment.toggle()
                    }) {
                        Image(systemName: "chevron.down.circle.fill")
                            .renderingMode(.original)
                            .imageScale(.large)
                            .foregroundColor(.black | .secondary)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                    }
                    Spacer()
                }
                
            }
        }
    }
    
    private var showsDayPicker: Bool {
        viewModel.document?.segments != nil && documentViewOperator.shouldShowNavigationBar && documentViewOperator.segmentChipsEnabled
    }

    @ViewBuilder private var dayPicker: some View {
        let segments = viewModel.document?.segments ?? []
        if documentViewOperator.segmentChipsStyle == .menu {
            Menu {
                ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                    Button(action: {
                        documentViewOperator.activeTab = index
                    }){
                        Group {
                            Text(segment.title)

                            if let date = segment.date {
                                Text(date.date.stringReadDate()
                                    .replacingLastOccurrence(of: Constants.StringsToBeReplaced.saturday,
                                                             with: Constants.StringsToBeReplaced.sabbath))
                            } else if let subtitle = segment.subtitle {
                                Text(subtitle)
                            }
                        }

                        if index == documentViewOperator.activeTab {
                            Image(systemName: "checkmark")
                                .tint(AppStyle.Resource.Section.Dropdown.chevronTint)
                        }
                    }
                }
            } label: {
                documentTitle
                    // for some reason iOS does not truncate the toolbar item label text, so we have to do it ourselves
                    .frame(maxWidth: screenSizeMonitor.screenSize.width * 0.5)
                    .fixedSize(horizontal: hasVerticalToolbar, vertical: false)
            }
        } else {
            documentTitle
            .onTapGesture {
                if !documentViewOperator.segmentChipsEnabled { return }
                documentViewOperator.showSegmentChips.toggle()
            }
        }
    }

    var documentTitle: some View {
        HStack {
            Text(documentViewOperator.navigationBarTitle)
                .lineLimit(1)
                .font(.headline)
                
            
            if documentViewOperator.segmentChipsEnabled {
                Image(systemName: documentViewOperator.showSegmentChips ? "chevron.up" : "chevron.down")
                    .imageScale(.small)
                    .foregroundColor((.black | .white).opacity(0.5))
            }
        }
    }

    func setup() async {
        if viewModel.document != nil { return }
        
        if let segmentName = segmentName {
            viewModel.selectedSegmentName = segmentName
        }
        
        await viewModel.retrieveDocument(documentIndex: documentIndex, completion: {
            Task {
                if let document = viewModel.document {
                    documentViewOperator.activeTab = viewModel.selectedSegmentIndex ?? 0
                    if let segments = document.segments {
                        documentViewOperator.segmentChipsEnabled = segments.count > 1
                        documentViewOperator.segmentChipsStyle = document.segmentChipsStyle ?? documentViewOperator.segmentChipsStyle
                        
                        for (index, segment) in segments.enumerated() {
                            documentViewOperator.setShowTabBar(segment.type == .block || segment.type == .video || segment.type == .pdf, tab: index)
                            documentViewOperator.navigationBarTitles[index] = segment.title
                            documentViewOperator.setShowCovers(segment.type == .block && ((document.cover != nil) || (segment.cover != nil)), tab: index)
                            documentViewOperator.setShowNavigationBar(segment.type == .pdf || segment.type == .video, tab: index)
                        }
                        ready = true
                    }
                    await resourceViewModel.downloadFonts(resourceIndex: document.resourceIndex)
                    Configuration.configureFontblaster()
                    
                    await resourceViewModel.saveProgress(documentId: document.id)
                    viewModel.retrieveDocumentUserInput(documentId: document.id)
                    await viewModel.retrievePDFAux(resourceIndex: document.resourceIndex, documentIndex: document.index)
                    await viewModel.retrieveVideoAux(resourceIndex: document.resourceIndex, documentIndex: document.index)
                    await viewModel.retrieveAudioAux(resourceIndex: document.resourceIndex, documentIndex: document.id)
                }
            }
        })
    }
}

struct DocumentView_Previews: PreviewProvider {
    static var previews: some View {
        DocumentView(documentIndex: "en/devo/test/blocks").environmentObject(ScreenSizeMonitor())
    }
}
