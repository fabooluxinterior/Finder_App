allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
// Some plugins (for example the ZEGOCLOUD audio engine) still compile against an old Android API level that their own
// dependencies no longer accept. Compile every plugin library against the same level as the app.
subprojects {
    afterEvaluate {
        if (plugins.hasPlugin("com.android.library")) {
            val ext = extensions.findByName("android")
            val setter = ext?.javaClass?.methods?.firstOrNull { it.name == "setCompileSdk" && it.parameterCount == 1 }
            try {
                setter?.invoke(ext, 36)
            } catch (_: Exception) {
            }
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
