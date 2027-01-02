import SwiftUI
import PhotosUI
import UIKit

extension DailyLogView {
    var compactLogLayout: some View {
        let request = queryRequest
        return List {
            todayReportEntry
            searchPanelSection
            modePickerSection
            if !usesSplitLogLayout && queryModel.hasFilters {
                activeFilterBannerSection
            }
            logDetailContent
        }
        .task(id: request) {
            guard !Task.isCancelled, queryRequest == request else { return }
            await queryModel.refresh(request, logs: sourceLogs, titles: queryResults.titles)
            if !Task.isCancelled, queryRequest == request { photoSelection.prune(for: request, in: queryModel) }
        }
        .onChange(of: photoSelection.filter) { photoSelection.prune(for: queryRequest, in: queryModel) }
    }

    var activeFilterBannerSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let projectId = queryModel.projectID,
                       let project = store.projectStore.projectsByID[projectId] {
                        Label(project.name, systemImage: "folder.fill")
                            .foregroundStyle(Color.appDoc)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.appDocSurfaceSubtle, in: Capsule())
                    }
                    if queryModel.isDateFilterActive {
                        let rangeText = String(
                            format: AppLocalization.string("dailylog.activeFilter.dateRange"),
                            Formatters.date.string(from: queryModel.filterStart),
                            Formatters.date.string(from: queryModel.filterEnd)
                        )
                        Button {
                            showDateFilter = true
                        } label: {
                            Label(rangeText, systemImage: "calendar")
                                .foregroundStyle(Color.appPrimaryAction)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.appPrimarySurfaceSubtle, in: Capsule())
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Button {
                        AppHaptics.impact(.light)
                        queryModel.clearFilters()
                    } label: {
                        Label(AppLocalization.string("清除筛选"), systemImage: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .font(.subheadline.weight(.medium))
            }
        }
    }

    var searchPanelSection: some View {
        @Bindable var queryModel = queryModel
        return Section(AppLocalization.string("快速查找")) {
            InlineSearchPanel(
                text: $queryModel.searchText,
                prompt: AppLocalization.string("按日期、内容、安全事项搜索"),
                suggestions: dailyLogSearchSuggestions,
                emptyStateText: AppLocalization.string("未找到匹配日志")
            ) { suggestion in
                queryModel.searchText = suggestion.title
                viewMode = .list
            }
        }
    }

    var modePickerSection: some View {
        Section {
            Picker(AppLocalization.string("视图"), selection: $viewMode) {
                ForEach(DailyLogMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    var splitFilterSection: some View {
        @Bindable var queryModel = queryModel
        return Section(AppLocalization.string("筛选")) {
            Picker(AppLocalization.string("项目"), selection: $queryModel.projectID) {
                Text(AppLocalization.string("全部项目")).tag(nil as UUID?)
                ForEach(store.projects) { project in
                    Text(project.name).tag(project.id as UUID?)
                }
            }
            Button {
                showDateFilter = true
            } label: {
                Label(queryModel.isDateFilterActive ? AppLocalization.string("调整日期筛选") : AppLocalization.string("日期筛选"), systemImage: "calendar")
            }
            if queryModel.hasFilters {
                Button(AppLocalization.string("清除筛选")) {
                    queryModel.clearFilters()
                }
            }
        }
    }

    @ViewBuilder
    var logDetailContent: some View {
        let results = queryResults
        if results.logs.isEmpty {
            let hasFilter = !queryModel.searchText.isEmpty || queryModel.hasFilters
            ContentUnavailableView {
                Label(AppLocalization.string("暂无施工日志"), systemImage: "book.pages")
            } description: {
                Text(AppLocalization.string("添加日志后可按项目、日期、内容和安全事项检索"))
            } actions: {
                if hasFilter {
                    Button(AppLocalization.string("清除筛选")) {
                        queryModel.clearFilters(includingSearch: true)
                    }
                    .buttonStyle(.bordered)
                }
                Button {
                    prepareComposer()
                    showAdd = true
                } label: {
                    Label(AppLocalization.string("写日志"), systemImage: "plus.circle.fill")
                }
                .buttonStyle(.appProminent())
            }
        } else if viewMode == .list {
            let rows = results.logs.prefix(queryModel.visibleLogCount)
            let more = rows.count < results.logs.count ? rows.last?.id : nil
            ForEach(rows) { log in
                DailyLogEntryRow(
                    log: log,
                    projectName: log.projectId.flatMap { projectId in
                        store.projectStore.projectsByID[projectId]?.name
                    },
                    linkedMethodTitles: log.linkedConstructionMethodIDs.compactMap { results.titles[$0] },
                    onOpenPhoto: { selectedPhotoContext = $0 }
                )
                    .onAppear {
                        if log.id == more { queryModel.loadMore(after: rows.count) }
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: false) {
                        Button(AppLocalization.string("复制")) { copyLogToToday(log) }
                            .tint(Color.appDoc)
                        Button(AppLocalization.string("编辑")) { startEdit(log) }
                            .tint(Color.appPrimaryAction)
                    }
            }
            .onDelete { offsets in
                deleteLogIds(offsets.compactMap { rows.indices.contains($0) ? rows[$0].id : nil })
            }
        } else if viewMode == .calendar {
            calendarContent
        } else {
            photoWallContent
        }
    }

    var calendarContent: some View {
        let results = queryResults
        let calendarIndex = results.calendar
        let selectedDateLogs = calendarIndex.logs(on: selectedCalendarDate)

        return Group {
            Section {
                VStack(spacing: AppSpacing.normal) {
                    HStack {
                        Button {
                            moveMonth(-1)
                        } label: {
                            Image(systemName: "chevron.left")
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(AppLocalization.string("上个月"))
                        .accessibilityHint(AppLocalization.string("查看上个月日志"))
                        Spacer()
                        Button {
                            jumpToToday()
                        } label: {
                            Text(isCalendarOnCurrentMonth && isTodaySelected ? AppLocalization.string("今天") : AppLocalization.string("回到今天"))
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule()
                                        .fill(Color.appPrimarySurfaceSubtle)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(AppLocalization.string("回到今天"))
                        .accessibilityHint(AppLocalization.string("返回本月并选中今天"))
                        Button {
                            moveMonth(1)
                        } label: {
                            Image(systemName: "chevron.right")
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(AppLocalization.string("下个月"))
                        .accessibilityHint(AppLocalization.string("查看下个月日志"))
                    }
                    .overlay {
                        Button {
                            jumpToToday()
                        } label: {
                            Text(monthTitle(calendarMonth))
                                .font(.headline)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(AppLocalization.string("当前月份，双击回到今天"))
                        .accessibilityHint(AppLocalization.string("返回本月并选中今天"))
                    }

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
                        ForEach([
                            AppLocalization.string("一"),
                            AppLocalization.string("二"),
                            AppLocalization.string("三"),
                            AppLocalization.string("四"),
                            AppLocalization.string("五"),
                            AppLocalization.string("六"),
                            AppLocalization.string("日")
                        ], id: \.self) { weekday in
                            Text(weekday)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                        }
                        ForEach(calendarDaySlots) { slot in
                            CalendarDayCell(
                                date: slot.date,
                                isSelected: slot.date.map { Calendar.current.isDate($0, inSameDayAs: selectedCalendarDate) } ?? false,
                                isToday: slot.date.map { Calendar.current.isDateInToday($0) } ?? false,
                                logs: slot.date.map { calendarIndex.logs(on: $0) } ?? []
                            ) {
                                if let date = slot.date {
                                    selectedCalendarDate = date
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section(dayTitle(selectedCalendarDate)) {
                if selectedDateLogs.isEmpty {
                    ContentUnavailableView {
                        Label(AppLocalization.string("当天暂无日志"), systemImage: "calendar.badge.exclamationmark")
                    } description: {
                        Text(AppLocalization.string("可切换日期或新增一条施工日志。"))
                    } actions: {
                        Button {
                            prepareComposer()
                            if canPrefillComposer { composer.date = .day(CalendarDay(date: selectedCalendarDate)) }
                            showAdd = true
                        } label: {
                            Label(AppLocalization.string("写日志"), systemImage: "plus.circle.fill")
                        }
                        .buttonStyle(.appProminent())
                    }
                } else {
                    ForEach(selectedDateLogs) { log in
                        DailyLogEntryRow(
                            log: log,
                            projectName: log.projectId.flatMap { projectId in
                                store.projectStore.projectsByID[projectId]?.name
                            },
                            linkedMethodTitles: log.linkedConstructionMethodIDs.compactMap { results.titles[$0] },
                            onOpenPhoto: { selectedPhotoContext = $0 }
                        )
                            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                Button(AppLocalization.string("复制")) { copyLogToToday(log) }
                                    .tint(Color.appDoc)
                                Button(AppLocalization.string("编辑")) { startEdit(log) }
                                    .tint(Color.appPrimaryAction)
                            }
                    }
                    .onDelete { offsets in
                        let ids = offsets.compactMap { selectedDateLogs.indices.contains($0) ? selectedDateLogs[$0].id : nil }
                        deleteLogIds(ids)
                    }
                }
            }
        }
    }

    var photoWallContent: some View {
        let results = queryResults
        @Bindable var selection = photoSelection
        return DailyLogPhotoWallSection(
            items: results.photos(tag: selection.filter),
            projects: store.projectStore.projectsByID,
            photoTagFilter: $selection.filter,
            isPhotoSelecting: $selection.isSelecting,
            selectedPhotoKeys: $selection.keys,
            batchPhotoTag: $selection.batchTag,
            hasRectificationPair: { results.pairedLogs.contains($0) },
            selectionKey: { $0.selectionKey },
            onToggleSelection: selection.toggle,
            onOpenPhoto: { selectedPhotoContext = $0 },
            onApplyBatchTag: applyBatchTagToSelectedPhotos,
            onExport: exportPhotoWallPDF(items:)
        )
        .disabled(queryModel.editableResults(for: queryRequest) == nil)
    }
}

extension DailyLogView {
    @ToolbarContentBuilder
    var logToolbar: some ToolbarContent {
        if !usesSplitLogLayout {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    @Bindable var queryModel = queryModel
                    Picker(AppLocalization.string("项目"), selection: $queryModel.projectID) {
                        Text(AppLocalization.string("全部项目")).tag(nil as UUID?)
                        ForEach(store.projects) { project in
                            Text(project.name).tag(project.id as UUID?)
                        }
                    }
                    Button {
                        showDateFilter = true
                    } label: {
                        Label(queryModel.isDateFilterActive ? AppLocalization.string("调整日期筛选") : AppLocalization.string("日期筛选"), systemImage: "calendar")
                    }
                    if queryModel.hasFilters {
                        Button(AppLocalization.string("清除筛选")) {
                            queryModel.clearFilters()
                        }
                    }
                } label: {
                    Image(systemName: queryModel.hasFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        .visibleIconStyle()
                }
                .buttonStyle(.appIcon())
                .accessibilityLabel(AppLocalization.string("筛选与排序"))
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                prepareComposer()
                showAdd = true
            } label: {
                Image(systemName: "plus").visibleIconStyle()
            }
            .buttonStyle(.appIcon())
            .accessibilityLabel(AppLocalization.string("新建施工日志"))
        }
    }

    var dateFilterSheet: some View {
        @Bindable var queryModel = queryModel
        return AppBusinessFormSheet(
            title: AppLocalization.string("日期筛选"),
            cancelTitle: AppLocalization.string("清除"),
            primaryActionTitle: AppLocalization.string("确定"),
            onCancel: {
                queryModel.isDateFilterActive = false
                showDateFilter = false
            },
            onPrimaryAction: {
                queryModel.isDateFilterActive = true
                showDateFilter = false
            }
        ) {
            DatePicker(AppLocalization.string("开始"), selection: $queryModel.filterStart, displayedComponents: .date)
            DatePicker(AppLocalization.string("结束"), selection: $queryModel.filterEnd, displayedComponents: .date)
            Toggle(AppLocalization.string("启用日期筛选"), isOn: $queryModel.isDateFilterActive)
        }
        .presentationDetents([.medium])
    }
}
