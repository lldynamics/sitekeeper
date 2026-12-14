package com.chengjinfang.sitekeeper

import org.junit.Assert.assertEquals
import org.junit.Test

class SitekeeperNavTest {

    @Test
    fun `top level navigation has five unique routes`() {
        val destinations = SitekeeperDestination.entries
        assertEquals(5, destinations.size)
        assertEquals(5, destinations.map { it.route }.toSet().size)
        assertEquals(
            listOf("dashboard", "projects", "calculators", "quick_notes", "profile"),
            destinations.map { it.route },
        )
    }

    @Test
    fun `secondary routes do not collide with top level routes`() {
        val topLevelRoutes = SitekeeperDestination.entries.map { it.route }.toSet()
        assertEquals(false, topLevelRoutes.contains(CHECKLISTS_ROUTE))
        assertEquals(false, topLevelRoutes.contains(PROJECT_DETAIL_ROUTE))
        assertEquals("project_detail/proj-123", projectDetailRoute("proj-123"))
    }
}
