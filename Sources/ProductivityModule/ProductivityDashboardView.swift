import SwiftUI
import OpenNotchyCore

/// Primary SwiftUI dashboard for the OpenNotchy Focus tab.
public struct ProductivityDashboardView: View {
    private enum RightPaneTab: String, CaseIterable, Identifiable {
        case agenda = "Agenda"
        case notes = "Notes"

        var id: String { rawValue }
    }

    @ObservedObject public var pomodoroService: PomodoroTimerService
    @ObservedObject public var keepAwakeService: KeepAwakeService
    @ObservedObject public var calendarTasksService: CalendarTasksService
    @ObservedObject public var quickNotesService: QuickNotesService
    @ObservedObject public var weatherService: WeatherService
    @ObservedObject public var settingsStore: SettingsStore

    @State private var rightPane: RightPaneTab = .agenda
    @State private var newTaskTitle: String = ""

    public init(
        pomodoroService: PomodoroTimerService,
        keepAwakeService: KeepAwakeService,
        calendarTasksService: CalendarTasksService,
        quickNotesService: QuickNotesService,
        weatherService: WeatherService,
        settingsStore: SettingsStore
    ) {
        self.pomodoroService = pomodoroService
        self.keepAwakeService = keepAwakeService
        self.calendarTasksService = calendarTasksService
        self.quickNotesService = quickNotesService
        self.weatherService = weatherService
        self.settingsStore = settingsStore
    }

    public var body: some View {
        VStack(spacing: 10) {
            headerBar

            HStack(alignment: .top, spacing: 10) {
                leftColumn
                    .frame(width: 224)

                rightColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(12)
        .task {
            if weatherService.snapshot == nil && !weatherService.isLoading {
                await weatherService.refresh()
            }
            await calendarTasksService.refreshAll()
        }
        .onChange(of: settingsStore.weatherCity) { _ in
            Task {
                await weatherService.refresh()
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 8) {
            weatherPill

            Spacer(minLength: 6)

            Button {
                pomodoroService.toggleFocusMode()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: pomodoroService.isFocusModeEnabled ? "moon.fill" : "moon")
                        .font(.system(size: 11, weight: .semibold))
                    Text(pomodoroService.isFocusModeEnabled ? "Focus On" : "Focus Mode")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundColor(pomodoroService.isFocusModeEnabled ? NotchTheme.primaryText : NotchTheme.secondaryText)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(pomodoroService.isFocusModeEnabled ? NotchTheme.accentPurple.opacity(0.35) : NotchTheme.cardSurface)
                        .overlay(
                            Capsule()
                                .stroke(
                                    pomodoroService.isFocusModeEnabled ? NotchTheme.accentPurple.opacity(0.75) : NotchTheme.glassBorder,
                                    lineWidth: 0.75
                                )
                        )
                )
            }
            .buttonStyle(.plain)
        }
    }

    private var weatherPill: some View {
        Button {
            Task {
                await weatherService.refresh()
            }
        } label: {
            HStack(spacing: 6) {
                if weatherService.isLoading {
                    ProgressView()
                        .scaleEffect(0.55)
                        .frame(width: 13, height: 13)
                } else {
                    Image(systemName: weatherService.snapshot?.condition.systemImage ?? "cloud.sun.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(NotchTheme.accentOrange)
                }

                if let snapshot = weatherService.snapshot {
                    Text(snapshot.formattedTemperature(useFahrenheit: settingsStore.useFahrenheit))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(NotchTheme.primaryText)
                        .monospacedDigit()
                    Text(snapshot.cityName)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundColor(NotchTheme.secondaryText)
                        .lineLimit(1)
                } else {
                    Text(weatherService.errorMessage == nil ? settingsStore.weatherCity : "Retry Weather")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(NotchTheme.secondaryText)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(NotchTheme.cardSurface)
                    .overlay(
                        Capsule()
                            .stroke(NotchTheme.glassBorder, lineWidth: 0.75)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Left Column (Timer + Keep Awake)

    private var leftColumn: some View {
        VStack(spacing: 10) {
            timerCard
            keepAwakeCard
        }
    }

    private var timerCard: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(TimerMode.allCases) { mode in
                    Button {
                        pomodoroService.selectMode(mode)
                    } label: {
                        Text(mode.title)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(pomodoroService.mode == mode ? NotchTheme.primaryText : NotchTheme.secondaryText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Capsule()
                                    .fill(pomodoroService.mode == mode ? NotchTheme.glassHighlight : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if pomodoroService.mode == .pomodoro {
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundColor(NotchTheme.accentGreen)
                        Text("\(pomodoroService.completedWorkSessions)")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(NotchTheme.secondaryText)
                            .monospacedDigit()
                    }
                }
            }

            ZStack {
                Circle()
                    .stroke(NotchTheme.glassHighlight, lineWidth: 6)

                Circle()
                    .trim(from: 0, to: CGFloat(pomodoroService.progress))
                    .stroke(
                        timerAccentColor,
                        style: StrokeStyle(lineWidth: 6, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(NotchTheme.quickSpring, value: pomodoroService.progress)

                VStack(spacing: 2) {
                    Text(pomodoroService.formattedRemainingTime)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundColor(NotchTheme.primaryText)
                        .monospacedDigit()

                    Text(pomodoroService.activeTitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(NotchTheme.secondaryText)
                        .lineLimit(1)
                }
            }
            .frame(width: 104, height: 104)

            if pomodoroService.mode == .pomodoro {
                HStack(spacing: 4) {
                    ForEach(PomodoroPhase.allCases) { phase in
                        Button {
                            pomodoroService.selectPhase(phase)
                        } label: {
                            Text(phase.shortTitle)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(pomodoroService.phase == phase ? NotchTheme.primaryText : NotchTheme.tertiaryText)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule()
                                        .fill(pomodoroService.phase == phase ? timerAccentColor.opacity(0.28) : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                HStack(spacing: 4) {
                    ForEach([5, 10, 15, 30], id: \.self) { minutes in
                        let seconds = TimeInterval(minutes * 60)
                        Button {
                            pomodoroService.startCustomTimer(duration: seconds, label: "\(minutes)m Timer")
                        } label: {
                            Text("\(minutes)m")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(
                                    Int(pomodoroService.customDurationSeconds) == minutes * 60
                                        ? NotchTheme.primaryText
                                        : NotchTheme.secondaryText
                                )
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule()
                                        .fill(NotchTheme.cardSurfaceHover)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 10) {
                Button {
                    pomodoroService.reset()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(NotchTheme.secondaryText)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(NotchTheme.cardSurfaceHover))
                }
                .buttonStyle(.plain)

                Button {
                    pomodoroService.toggleStartPause()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: pomodoroService.isRunning ? "pause.fill" : "play.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text(pomodoroService.isRunning ? "Pause" : "Start")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundColor(NotchTheme.primaryText)
                    .padding(.horizontal, 14)
                    .frame(height: 28)
                    .background(Capsule().fill(timerAccentColor))
                }
                .buttonStyle(.plain)

                Button {
                    pomodoroService.skip()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(NotchTheme.secondaryText)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(NotchTheme.cardSurfaceHover))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .notchGlassCard(cornerRadius: 14)
    }

    private var timerAccentColor: Color {
        if pomodoroService.mode == .custom {
            return NotchTheme.accentBlue
        }
        switch pomodoroService.phase {
        case .work: return NotchTheme.accentOrange
        case .shortBreak: return NotchTheme.accentGreen
        case .longBreak: return NotchTheme.accentBlue
        }
    }

    private var keepAwakeCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: keepAwakeService.isActive ? "cup.and.saucer.fill" : "cup.and.saucer")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(keepAwakeService.isActive ? NotchTheme.accentGreen : NotchTheme.secondaryText)
                    Text("Keep Awake")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(NotchTheme.primaryText)
                }

                Spacer()

                if keepAwakeService.isActive {
                    Text(keepAwakeService.formattedRemainingTime)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(NotchTheme.accentGreen)
                        .monospacedDigit()
                }

                Button {
                    keepAwakeService.toggle()
                } label: {
                    Text(keepAwakeService.isActive ? "On" : "Off")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(NotchTheme.primaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(keepAwakeService.isActive ? NotchTheme.accentGreen.opacity(0.45) : NotchTheme.cardSurfaceHover)
                        )
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 4) {
                ForEach(KeepAwakePreset.allCases) { preset in
                    let isSelected = keepAwakeService.selectedPreset == preset
                    Button {
                        keepAwakeService.selectPreset(preset)
                    } label: {
                        Text(preset == .indefinite ? "∞" : preset.title)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(isSelected ? NotchTheme.primaryText : NotchTheme.secondaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(isSelected ? NotchTheme.glassHighlight : NotchTheme.cardSurface)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .notchGlassCard(cornerRadius: 14)
    }

    // MARK: - Right Column (Agenda / Quick Notes)

    private var rightColumn: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(RightPaneTab.allCases) { tab in
                    Button {
                        rightPane = tab
                    } label: {
                        Text(tab.rawValue)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(rightPane == tab ? NotchTheme.primaryText : NotchTheme.secondaryText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(rightPane == tab ? NotchTheme.glassHighlight : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if rightPane == .agenda {
                    Button {
                        Task { await calendarTasksService.refreshAll() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(NotchTheme.secondaryText)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        quickNotesService.createNote()
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(NotchTheme.accentBlue)
                    }
                    .buttonStyle(.plain)
                }
            }

            if rightPane == .agenda {
                agendaPane
            } else {
                quickNotesPane
            }
        }
        .padding(10)
        .notchGlassCard(cornerRadius: 14)
    }

    private var agendaPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            nextMeetingSection
            Divider().background(NotchTheme.glassBorder)
            remindersSection
        }
    }

    private var nextMeetingSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label("Next Meeting", systemImage: "calendar")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(NotchTheme.secondaryText)
                Spacer()
                if let summary = calendarTasksService.nextMeetingSummary() {
                    Text(summary)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(NotchTheme.accentBlue)
                        .lineLimit(1)
                }
            }

            if calendarTasksService.calendarAccess != .authorized {
                HStack {
                    Text(calendarTasksService.calendarAccess == .notDetermined
                         ? "Connect Calendar to see upcoming meetings."
                         : "Calendar access is disabled in System Settings.")
                        .font(.system(size: 11))
                        .foregroundColor(NotchTheme.tertiaryText)
                        .lineLimit(2)
                    Spacer()
                    if calendarTasksService.calendarAccess == .notDetermined {
                        Button("Allow") {
                            Task { await calendarTasksService.requestCalendarAccess() }
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(NotchTheme.primaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(NotchTheme.accentBlue))
                        .buttonStyle(.plain)
                    }
                }
            } else if let meeting = calendarTasksService.nextMeeting {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(meeting.title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(NotchTheme.primaryText)
                            .lineLimit(1)
                        Text("\(meeting.startDate.formatted(date: .omitted, time: .shortened)) – \(meeting.endDate.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 10.5))
                            .foregroundColor(NotchTheme.secondaryText)
                    }

                    Spacer()

                    if let joinURL = meeting.joinURL {
                        Button {
                            calendarTasksService.openMeetingURL(joinURL)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "video.fill")
                                    .font(.system(size: 10))
                                Text("Join")
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .foregroundColor(NotchTheme.primaryText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(NotchTheme.accentGreen))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(NotchTheme.cardSurface)
                )
            } else {
                Text("No upcoming meetings in the next 24 hours.")
                    .font(.system(size: 11))
                    .foregroundColor(NotchTheme.tertiaryText)
            }
        }
    }

    private var remindersSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Tasks", systemImage: "checklist")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(NotchTheme.secondaryText)
                Spacer()
                Text("\(calendarTasksService.tasks.count)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(NotchTheme.tertiaryText)
                    .monospacedDigit()
            }

            if calendarTasksService.remindersAccess != .authorized {
                HStack {
                    Text(calendarTasksService.remindersAccess == .notDetermined
                         ? "Connect Reminders to manage your tasks."
                         : "Reminders access is disabled in System Settings.")
                        .font(.system(size: 11))
                        .foregroundColor(NotchTheme.tertiaryText)
                        .lineLimit(2)
                    Spacer()
                    if calendarTasksService.remindersAccess == .notDetermined {
                        Button("Allow") {
                            Task { await calendarTasksService.requestRemindersAccess() }
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(NotchTheme.primaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(NotchTheme.accentBlue))
                        .buttonStyle(.plain)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    TextField("Add a reminder...", text: $newTaskTitle)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .foregroundColor(NotchTheme.primaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(NotchTheme.cardSurface)
                        )
                        .onSubmit {
                            submitNewTask()
                        }

                    Button {
                        submitNewTask()
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(NotchTheme.primaryText)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(NotchTheme.accentBlue))
                    }
                    .buttonStyle(.plain)
                    .disabled(newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if calendarTasksService.tasks.isEmpty {
                    Text("All caught up.")
                        .font(.system(size: 11))
                        .foregroundColor(NotchTheme.tertiaryText)
                        .padding(.top, 4)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(calendarTasksService.tasks.prefix(12)) { task in
                                HStack(spacing: 7) {
                                    Button {
                                        Task { await calendarTasksService.toggleTask(task) }
                                    } label: {
                                        Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 13))
                                            .foregroundColor(task.isCompleted ? NotchTheme.accentGreen : NotchTheme.secondaryText)
                                    }
                                    .buttonStyle(.plain)

                                    Text(task.title)
                                        .font(.system(size: 11.5))
                                        .foregroundColor(NotchTheme.primaryText)
                                        .lineLimit(1)

                                    Spacer()

                                    if let dueDate = task.dueDate {
                                        Text(dueDate.formatted(date: .abbreviated, time: .omitted))
                                            .font(.system(size: 10))
                                            .foregroundColor(NotchTheme.tertiaryText)
                                    }
                                }
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(NotchTheme.cardSurface)
                                )
                            }
                        }
                    }
                    .frame(maxHeight: 135)
                }
            }
        }
    }

    private var quickNotesPane: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5))
                    .foregroundColor(NotchTheme.tertiaryText)
                TextField("Search notes...", text: $quickNotesService.searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundColor(NotchTheme.primaryText)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(NotchTheme.cardSurface)
            )

            if quickNotesService.filteredNotes.isEmpty {
                VStack(spacing: 6) {
                    Text(quickNotesService.notes.isEmpty ? "No quick notes yet." : "No matching notes.")
                        .font(.system(size: 11))
                        .foregroundColor(NotchTheme.tertiaryText)
                    if quickNotesService.notes.isEmpty {
                        Button("New Note") {
                            quickNotesService.createNote()
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(NotchTheme.primaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(NotchTheme.accentBlue))
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 140)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(quickNotesService.filteredNotes) { note in
                            let isSelected = quickNotesService.selectedNote?.id == note.id
                            Button {
                                quickNotesService.selectedNoteID = note.id
                            } label: {
                                HStack(spacing: 4) {
                                    if note.isPinned {
                                        Image(systemName: "pin.fill")
                                            .font(.system(size: 9))
                                            .foregroundColor(NotchTheme.accentOrange)
                                    }
                                    Text(note.displayTitle)
                                        .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                                        .foregroundColor(isSelected ? NotchTheme.primaryText : NotchTheme.secondaryText)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule()
                                        .fill(isSelected ? NotchTheme.glassHighlight : NotchTheme.cardSurface)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if let activeNote = quickNotesService.selectedNote {
                    VStack(spacing: 6) {
                        HStack(spacing: 6) {
                            TextField(
                                "Note title",
                                text: Binding(
                                    get: { activeNote.title },
                                    set: { quickNotesService.updateNote(id: activeNote.id, title: $0) }
                                )
                            )
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(NotchTheme.primaryText)

                            Button {
                                quickNotesService.togglePin(id: activeNote.id)
                            } label: {
                                Image(systemName: activeNote.isPinned ? "pin.fill" : "pin")
                                    .font(.system(size: 11))
                                    .foregroundColor(activeNote.isPinned ? NotchTheme.accentOrange : NotchTheme.secondaryText)
                            }
                            .buttonStyle(.plain)

                            Button {
                                quickNotesService.deleteNote(id: activeNote.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 11))
                                    .foregroundColor(NotchTheme.accentRed.opacity(0.85))
                            }
                            .buttonStyle(.plain)
                        }

                        TextEditor(
                            text: Binding(
                                get: { activeNote.content },
                                set: { quickNotesService.updateNote(id: activeNote.id, content: $0) }
                            )
                        )
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundColor(NotchTheme.primaryText)
                        .scrollContentBackground(.hidden)
                        .padding(6)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(NotchTheme.cardSurface)
                        )
                        .frame(minHeight: 120, maxHeight: 160)
                    }
                }
            }
        }
    }

    private func submitNewTask() {
        let title = newTaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        newTaskTitle = ""
        Task {
            await calendarTasksService.addTask(title: title)
        }
    }
}
