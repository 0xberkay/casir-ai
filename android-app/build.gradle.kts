plugins {
    id("com.android.application") version "9.5.1" apply false
    // AGP 9+ has built-in Kotlin support; org.jetbrains.kotlin.android is no longer applied.
    id("org.jetbrains.kotlin.plugin.compose") version "2.3.21" apply false
}
