import javax.inject.Inject
import org.gradle.process.ExecOperations
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
}

android {
    namespace = "io.github.rjdestigter.financy"
    compileSdk = 35
    buildToolsVersion = "35.0.1"

    defaultConfig {
        applicationId = "io.github.rjdestigter.financy"
        minSdk = 28
        targetSdk = 35
        versionCode = 1
        versionName = "0.1"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        ndk { abiFilters += listOf("arm64-v8a", "x86_64") }
    }

    buildTypes {
        release {
            // R8 shrinks the Kotlin and Compose code and drops unused resources (rules: proguard-rules.pro).
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures {
        compose = true
    }
    packaging {
        // The libraries are stripped when they're built (scripts/android-libs.sh).
        jniLibs.keepDebugSymbols += "**/*.so"
    }
}

kotlin {
    compilerOptions { jvmTarget.set(JvmTarget.JVM_17) }
}

/**
 * Builds the engine's bridge and the JNI shim for each ABI (scripts/android-libs.sh), or copies them from `prebuilt`:
 * CI builds them in the Swift image and passes `-Pfinancy.jniLibs=<dir>`.
 */
abstract class FinanceLibsTask : DefaultTask() {
    @get:InputFiles
    @get:PathSensitive(PathSensitivity.RELATIVE)
    abstract val sources: ConfigurableFileCollection

    @get:Input
    @get:Optional
    abstract val prebuilt: Property<String>

    @get:Internal
    abstract val script: RegularFileProperty

    @get:OutputDirectory
    abstract val outputDir: DirectoryProperty

    @get:Inject
    abstract val exec: ExecOperations

    @get:Inject
    abstract val files: FileSystemOperations

    @TaskAction
    fun build() {
        val out = outputDir.get().asFile
        files.delete { delete(out) }
        val from = prebuilt.orNull
        if (from != null) {
            files.copy { from(from); into(out) }
            return
        }
        exec.exec { commandLine(script.get().asFile.path, out.path) }
    }
}

val repo = rootProject.layout.projectDirectory.dir("..")
val buildFinanceLibs = tasks.register<FinanceLibsTask>("buildFinanceLibs") {
    group = "build"
    description = "Builds libFinanceMobile.so and the JNI shim for arm64-v8a and x86_64."
    sources.from(
        repo.file("Package.swift"),
        repo.dir("Sources/FinanceCore"),
        repo.dir("Sources/FinanceMobile"),
        repo.file("scripts/android-libs.sh"),
        layout.projectDirectory.dir("src/main/c"),
    )
    providers.gradleProperty("financy.jniLibs").orNull?.let {
        prebuilt.set(file(it).path)
        // Their contents, so libraries rebuilt in the same place are copied again.
        sources.from(file(it))
    }
    script.set(repo.file("scripts/android-libs.sh"))
    outputDir.set(layout.buildDirectory.dir("generated/financyJniLibs"))
}

androidComponents {
    onVariants { variant ->
        variant.sources.jniLibs?.addGeneratedSourceDirectory(buildFinanceLibs, FinanceLibsTask::outputDir)
    }
    // The release is for phones, which are arm64-v8a: x86_64 is for the emulator and the tests, which use debug builds.
    // Its libraries are packed compressed: a much smaller download, unpacked once when it's installed.
    onVariants(selector().withBuildType("release")) { variant ->
        variant.packaging.jniLibs.excludes.add("lib/x86_64/**")
        variant.packaging.jniLibs.useLegacyPackaging.set(true)
    }
}

dependencies {
    val composeBom = platform(libs.androidx.compose.bom)
    implementation(composeBom)
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.compose.material.icons.core)
    implementation(libs.androidx.compose.ui.tooling.preview)
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.lifecycle.runtime.compose)
    debugImplementation(libs.androidx.compose.ui.tooling)
    debugImplementation(libs.androidx.compose.ui.test.manifest)

    testImplementation(libs.junit)

    androidTestImplementation(composeBom)
    androidTestImplementation(libs.androidx.compose.ui.test.junit4)
    androidTestImplementation(libs.androidx.test.runner)
    androidTestImplementation(libs.androidx.test.ext.junit)
}
