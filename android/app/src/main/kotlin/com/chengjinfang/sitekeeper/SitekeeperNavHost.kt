package com.chengjinfang.sitekeeper

import androidx.annotation.StringRes
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Apartment
import androidx.compose.material.icons.filled.Calculate
import androidx.compose.material.icons.filled.Dashboard
import androidx.compose.material.icons.filled.EditNote
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.outlined.Apartment
import androidx.compose.material.icons.outlined.Calculate
import androidx.compose.material.icons.outlined.Dashboard
import androidx.compose.material.icons.outlined.EditNote
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavDestination.Companion.hierarchy
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.NavHostController
import androidx.navigation.NavType
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import androidx.navigation.navArgument
import com.chengjinfang.sitekeeper.feature.calculators.CalculatorsRoute
import com.chengjinfang.sitekeeper.feature.checklists.ChecklistsRoute
import com.chengjinfang.sitekeeper.feature.dashboard.DashboardRoute
import com.chengjinfang.sitekeeper.feature.dashboard.DashboardViewModel
import com.chengjinfang.sitekeeper.feature.profile.ProfileRoute
import com.chengjinfang.sitekeeper.feature.profile.ProfileViewModel
import com.chengjinfang.sitekeeper.feature.projects.ProjectDetailRoute
import com.chengjinfang.sitekeeper.feature.projects.ProjectsRoute
import com.chengjinfang.sitekeeper.feature.projects.ProjectsViewModel
import com.chengjinfang.sitekeeper.feature.quicknote.QuickNotesRoute
import java.net.URLEncoder

enum class SitekeeperDestination(
    val route: String,
    @StringRes val labelRes: Int,
    val selectedIcon: ImageVector,
    val unselectedIcon: ImageVector,
) {
    DASHBOARD(
        route = "dashboard",
        labelRes = R.string.nav_dashboard,
        selectedIcon = Icons.Filled.Dashboard,
        unselectedIcon = Icons.Outlined.Dashboard,
    ),
    PROJECTS(
        route = "projects",
        labelRes = R.string.nav_projects,
        selectedIcon = Icons.Filled.Apartment,
        unselectedIcon = Icons.Outlined.Apartment,
    ),
    CALCULATORS(
        route = "calculators",
        labelRes = R.string.nav_calculators,
        selectedIcon = Icons.Filled.Calculate,
        unselectedIcon = Icons.Outlined.Calculate,
    ),
    QUICK_NOTES(
        route = "quick_notes",
        labelRes = R.string.nav_quicknote,
        selectedIcon = Icons.Filled.EditNote,
        unselectedIcon = Icons.Outlined.EditNote,
    ),
    PROFILE(
        route = "profile",
        labelRes = R.string.nav_profile,
        selectedIcon = Icons.Filled.Person,
        unselectedIcon = Icons.Outlined.Person,
    ),
}

internal const val CHECKLISTS_ROUTE = "checklists"
internal const val PROJECT_DETAIL_ARG_ID = "projectId"
internal const val PROJECT_DETAIL_ROUTE = "project_detail/{$PROJECT_DETAIL_ARG_ID}"

internal fun projectDetailRoute(projectId: String): String =
    "project_detail/${URLEncoder.encode(projectId, Charsets.UTF_8.name()).replace("+", "%20")}"

@Composable
fun SitekeeperNavHost(
    container: AppContainer,
    navController: NavHostController = rememberNavController(),
) {
    val projectsViewModel: ProjectsViewModel = viewModel(
        factory = ProjectsViewModel.factory(
            projectDao = container.projectDao,
            backupSnapshotRoomStore = container.backupSnapshotRoomStore,
            attachmentStorage = container.attachmentStorage,
        ),
    )
    val dashboardViewModel: DashboardViewModel = viewModel(
        factory = DashboardViewModel.factory(
            projectDao = container.projectDao,
            siteTodoDao = container.siteTodoDao,
            projectFinancialRecordDao = container.projectFinancialRecordDao,
        ),
    )
    val profileViewModel: ProfileViewModel = viewModel(
        factory = ProfileViewModel.factory(
            userPreferencesRepository = container.userPreferencesRepository,
            projectDao = container.projectDao,
            backupSnapshotRoomStore = container.backupSnapshotRoomStore,
            attachmentStorage = container.attachmentStorage,
            cacheDir = container.cacheDir,
            appVersion = BuildConfig.VERSION_NAME,
            appBuild = BuildConfig.VERSION_CODE.toString(),
            onRestorePreparing = container::markRestorePreparing,
            onRestoreStarted = container::markRestoreApplying,
            onRestoreFinished = { needsRecovery ->
                if (needsRecovery) container.requireRestoreRecovery() else container.markRecoveryReady()
            },
        ),
    )

    val navBackStackEntry by navController.currentBackStackEntryAsState()
    val currentDestination = navBackStackEntry?.destination
    val showBottomBar = currentDestination?.route !in setOf(CHECKLISTS_ROUTE, PROJECT_DETAIL_ROUTE)

    Scaffold(
        modifier = Modifier.fillMaxSize(),
        containerColor = MaterialTheme.colorScheme.background,
        bottomBar = {
            if (showBottomBar) {
                NavigationBar {
                    SitekeeperDestination.entries.forEach { destination ->
                        val selected = currentDestination?.hierarchy?.any {
                            it.route == destination.route
                        } == true
                        NavigationBarItem(
                            selected = selected,
                            onClick = { navController.navigateToTab(destination.route) },
                            icon = {
                                Icon(
                                    imageVector = if (selected) {
                                        destination.selectedIcon
                                    } else {
                                        destination.unselectedIcon
                                    },
                                    contentDescription = stringResource(destination.labelRes),
                                )
                            },
                            label = {
                                Text(
                                    text = stringResource(destination.labelRes),
                                    style = MaterialTheme.typography.labelSmall,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            },
                        )
                    }
                }
            }
        },
    ) { innerPadding ->
        NavHost(
            navController = navController,
            startDestination = SitekeeperDestination.DASHBOARD.route,
            modifier = Modifier.fillMaxSize(),
        ) {
            composable(SitekeeperDestination.DASHBOARD.route) {
                DashboardRoute(
                    viewModel = dashboardViewModel,
                    contentPadding = innerPadding,
                    onOpenProjects = {
                        navController.navigateToTab(SitekeeperDestination.PROJECTS.route)
                    },
                    onCreateProject = {
                        projectsViewModel.openCreateDialog()
                        navController.navigateToTab(SitekeeperDestination.PROJECTS.route)
                    },
                    onOpenCalculators = {
                        navController.navigateToTab(SitekeeperDestination.CALCULATORS.route)
                    },
                    onOpenProfileBackup = {
                        navController.navigateToTab(SitekeeperDestination.PROFILE.route)
                    },
                    onOpenChecklists = {
                        navController.navigate(CHECKLISTS_ROUTE) {
                            launchSingleTop = true
                        }
                    },
                    onOpenQuickNotes = {
                        navController.navigateToTab(SitekeeperDestination.QUICK_NOTES.route)
                    },
                    onProjectClick = { projectId ->
                        navController.navigate(projectDetailRoute(projectId)) {
                            launchSingleTop = true
                        }
                    },
                )
            }

            composable(SitekeeperDestination.PROJECTS.route) {
                ProjectsRoute(
                    viewModel = projectsViewModel,
                    contentPadding = innerPadding,
                    onProjectClick = { projectId ->
                        navController.navigate(projectDetailRoute(projectId)) {
                            launchSingleTop = true
                        }
                    },
                )
            }

            composable(SitekeeperDestination.CALCULATORS.route) {
                CalculatorsRoute(
                    historyRecordRepository = container.historyRecordRepository,
                    contentPadding = innerPadding,
                )
            }

            composable(SitekeeperDestination.QUICK_NOTES.route) {
                QuickNotesRoute(
                    quickNoteDao = container.quickNoteDao,
                    projectDao = container.projectDao,
                    attachmentStorage = container.attachmentStorage,
                    backupSnapshotRoomStore = container.backupSnapshotRoomStore,
                    contentPadding = innerPadding,
                )
            }

            composable(SitekeeperDestination.PROFILE.route) {
                ProfileRoute(
                    viewModel = profileViewModel,
                    contentPadding = innerPadding,
                )
            }

            composable(CHECKLISTS_ROUTE) {
                ChecklistsRoute(
                    materialItemDao = container.materialItemDao,
                    quoteItemDao = container.quoteItemDao,
                    laborRecordDao = container.laborRecordDao,
                    projectDao = container.projectDao,
                    contentPadding = innerPadding,
                    onBackClick = { navController.popBackStack() },
                )
            }

            composable(
                route = PROJECT_DETAIL_ROUTE,
                arguments = listOf(
                    navArgument(PROJECT_DETAIL_ARG_ID) {
                        type = NavType.StringType
                    },
                ),
            ) { backStackEntry ->
                val projectId = backStackEntry.arguments?.getString(PROJECT_DETAIL_ARG_ID)
                    ?: return@composable
                ProjectDetailRoute(
                    projectId = projectId,
                    projectDao = container.projectDao,
                    dailyLogDao = container.dailyLogDao,
                    siteTodoDao = container.siteTodoDao,
                    progressTaskDao = container.progressTaskDao,
                    projectContactDao = container.projectContactDao,
                    projectFinancialRecordDao = container.projectFinancialRecordDao,
                    projectDrawingDao = container.projectDrawingDao,
                    projectDocumentDao = container.projectDocumentDao,
                    attachmentStorage = container.attachmentStorage,
                    backupSnapshotRoomStore = container.backupSnapshotRoomStore,
                    onBackClick = { navController.popBackStack() },
                    contentPadding = innerPadding,
                )
            }
        }
    }
}

private fun NavHostController.navigateToTab(route: String) {
    navigate(route) {
        popUpTo(graph.findStartDestination().id) {
            saveState = true
        }
        launchSingleTop = true
        restoreState = true
    }
}
