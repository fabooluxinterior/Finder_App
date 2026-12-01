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
// The on-device photo check plugin compiles Java for version 11 while Kotlin uses 17; make both agree (Java 17).
subprojects {
    if (name == "tflite_flutter") {
        afterEvaluate {
            val ext = extensions.findByName("android")
            if (ext != null) {
                val options = ext.javaClass.getMethod("getCompileOptions").invoke(ext)
                val v17 = JavaVersion.VERSION_17
                options.javaClass.getMethod("setSourceCompatibility", JavaVersion::class.java).invoke(options, v17)
                options.javaClass.getMethod("setTargetCompatibility", JavaVersion::class.java).invoke(options, v17)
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
