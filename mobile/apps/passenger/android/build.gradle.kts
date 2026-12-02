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

// flutter_stripe's stripe_android pulls com.stripe:stripe-android-issuing-push-provisioning, which
// needs play-services-tapandpay (not on public Maven). Only the dependency's lint-vital check
// resolves it at release time, so it is skipped for that plugin only; the app and other plugins are still linted.
subprojects {
    if (project.name == "stripe_android") {
        tasks.configureEach {
            if (name.startsWith("lintVital")) enabled = false
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
