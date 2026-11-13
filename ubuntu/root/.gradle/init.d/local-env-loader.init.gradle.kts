gradle.projectsLoaded {
    val localEnv = rootProject.file("local-env.gradle.kts")
    if (localEnv.exists()) {
        apply(from = localEnv)
    }
}
