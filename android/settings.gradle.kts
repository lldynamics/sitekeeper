pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}
rootProject.name = "sitekeeper-android"
include(
    ":app",
    ":core:model",
    ":core:backup",
    ":core:calc",
    ":core:database",
    ":core:datastore",
    ":core:file",
    ":core:ui",
    ":feature:dashboard",
    ":feature:projects",
    ":feature:calculators",
    ":feature:checklists",
    ":feature:quicknote",
    ":feature:profile",
)
