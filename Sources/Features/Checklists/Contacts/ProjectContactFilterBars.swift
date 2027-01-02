import SwiftUI

struct ProjectContactFilterBars: View {
    let projects: [Project]
    @Binding var selectedProjectId: UUID?
    @Binding var roleFilter: ProjectContactRole?

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.tight) {
            // 多项目时显示项目筛选
            if projects.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        contactFilterChip(title: AppLocalization.string("全部项目"), isSelected: selectedProjectId == nil, isColored: false) {
                            selectedProjectId = nil
                        }
                        ForEach(projects.sorted { $0.name < $1.name }) { project in
                            contactFilterChip(title: project.name, isSelected: selectedProjectId == project.id, isColored: true) {
                                selectedProjectId = project.id
                            }
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 4)
                }
            }

            // 角色筛选（可与项目筛选组合使用）
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    contactFilterChip(title: AppLocalization.string("全部"), isSelected: roleFilter == nil, isColored: false) {
                        roleFilter = nil
                    }
                    ForEach(ProjectContactRole.allCases, id: \.rawValue) { role in
                        contactFilterChip(title: role.displayName, isSelected: roleFilter == role, isColored: true) {
                            roleFilter = role
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 2)
            }
        }
    }

    private func contactFilterChip(title: String, isSelected: Bool, isColored: Bool, action: @escaping () -> Void) -> some View {
        Button {
            AppHaptics.impact(.light)
            action()
        } label: {
            Text(title)
                .font(.caption.weight(isSelected ? .bold : .semibold))
                .foregroundStyle(isSelected ? Color.appOnPrimaryAction : Color.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(isSelected ? Color.appPrimaryAction : Color.appSubCardBackground, in: Capsule())
                .overlay(
                    Capsule()
                        .stroke(isSelected ? Color.appPrimaryAction : Color.appEngineeringStroke, lineWidth: 1)
                )
                .frame(minHeight: 44)
                .contentShape(Capsule())
        }
        .buttonStyle(.appCard)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
