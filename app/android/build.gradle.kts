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
subprojects {
    project.evaluationDependsOn(":app")
}

// 强制所有子项目（含插件）使用 compileSdk 36，避免 AAR metadata 冲突
gradle.beforeProject {
    afterEvaluate {
        val ext = extensions.findByName("android") ?: return@afterEvaluate
        // 兼容新旧 AGP：反射调用 setCompileSdkVersion(Int)
        try {
            val m = ext.javaClass.getMethod("setCompileSdkVersion", Int::class.javaPrimitiveType)
            m.invoke(ext, 36)
        } catch (_: NoSuchMethodException) {
            // 新 AGP 可能用 compileSdk 属性
            try {
                val m = ext.javaClass.getMethod("setCompileSdk", Int::class.javaPrimitiveType)
                m.invoke(ext, 36)
            } catch (_: Exception) {}
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
