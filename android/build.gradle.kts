allprojects {
    repositories {
        google()
        mavenCentral()
        maven("https://maven.aliyun.com/repository/jcenter")
        // Decoder ffmpeg precompilado para Media3 (AC3/EAC3/DTS por software
        // en equipos sin decoder Dolby de plataforma). Mantenido por Jellyfin.
        maven("https://repo.jellyfin.org/releases")
    }
}

val newBuildDir = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.set(newBuildDir)

subprojects {
    val newSubprojectBuildDir = newBuildDir.dir(project.name)
    project.layout.buildDirectory.set(newSubprojectBuildDir)
}
subprojects {
    plugins.withId("com.android.library") {
        extensions.configure<com.android.build.gradle.LibraryExtension>("android") {
            compileSdk = 36
            if (namespace == null) {
                val safeProjectName = project.name.replace(Regex("[^A-Za-z0-9_]"), "_")
                namespace = "com.nexo.player.$safeProjectName"
            }
        }
    }

    afterEvaluate {
        extensions.findByType(com.android.build.gradle.BaseExtension::class.java)?.apply {
            compileSdkVersion(36)
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
