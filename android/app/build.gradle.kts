import java.io.FileInputStream
import java.util.Properties
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
    id("androidx.baselineprofile")
}

base {
    archivesName.set("nexo")
}

val localProperties = Properties()
val localPropertiesFile = rootProject.file("local.properties")
if (localPropertiesFile.exists()) {
    localPropertiesFile.reader(Charsets.UTF_8).use { localProperties.load(it) }
}

val flutterVersionCode = localProperties.getProperty("flutter.versionCode")?.toIntOrNull() ?: 1
val flutterVersionName = localProperties.getProperty("flutter.versionName") ?: "1.0"
val splitPerAbi = (project.findProperty("split-per-abi") as? String)?.toBoolean() == true
val useDebugSigning =
    ((project.findProperty("useDebugSigning") as? String)
        ?: System.getenv("NEXO_USE_DEBUG_SIGNING"))?.toBoolean() == true
val testApplicationIdSuffix =
    ((project.findProperty("testApplicationIdSuffix") as? String)
        ?: System.getenv("NEXO_TEST_APPLICATION_ID_SUFFIX"))
        ?.trim()
        ?.takeIf { it.startsWith(".") }
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

android {
    namespace = "com.nexo.player"
    compileSdk = 36
    // NDK 28 genera bibliotecas alineadas para paginas de 16 KB y coincide con
    // la version instalada/usada por esta aplicacion para Play Console.
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_1_8
        targetCompatibility = JavaVersion.VERSION_1_8
    }

    sourceSets {
        getByName("main").java.srcDir("src/main/kotlin")
    }

    defaultConfig {
        applicationId = "com.nexo.player"
        minSdk = flutter.minSdkVersion
        targetSdk = 36
        versionCode = flutterVersionCode
        versionName = flutterVersionName
        multiDexEnabled = true
        manifestPlaceholders["appLabel"] =
            if (testApplicationIdSuffix == null) "NEXO" else "NEXO DEV"

        if (!splitPerAbi) {
            ndk {
                abiFilters += listOf("armeabi-v7a", "arm64-v8a")
            }
        }
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storeFile = keystoreProperties["storeFile"]?.let { file(it) }
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }

    buildTypes {
        getByName("release") {
            testApplicationIdSuffix?.let {
                applicationIdSuffix = it
                versionNameSuffix = "-test"
            }
            signingConfig = if (keystorePropertiesFile.exists() && !useDebugSigning) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            // Preserve JNI entry points with targeted keep rules; optimize the
            // rest of the application, including the separate device-test build.
            isMinifyEnabled = true
            isShrinkResources = true
            ndk {
                // Keep native symbols outside the installed APK so Play
                // Console can decode crashes without increasing app size.
                debugSymbolLevel = "SYMBOL_TABLE"
            }
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }

        getByName("debug") {
            testApplicationIdSuffix?.let {
                applicationIdSuffix = it
                versionNameSuffix = "-test"
            }
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }

    // Flutter's profile type is created separately and does not inherit later
    // debug suffix changes. Keep instrumentation entry points in their own app
    // instead of accidentally packaging them with the production identity.
    buildTypes.configureEach {
        if (name == "profile") {
            testApplicationIdSuffix?.let {
                applicationIdSuffix = it
                versionNameSuffix = "-test"
            }
        }
    }

    packaging {
        jniLibs {
            // AGP 8.5.1+ aligns uncompressed native libraries on 16 KB
            // boundaries. Keep modern packaging so Play-generated APKs can
            // run directly on Android devices that use 16 KB memory pages.
            useLegacyPackaging = false
            excludes += setOf(
                "**/libmpv.so",
                "**/libmediakitandroidhelper.so",
                // IJK 0.8.8 bundled by this project only provides ARM JNI.
                // Shipping Flutter x86 without IJK would install successfully
                // and then fail as soon as playback starts.
                "**/x86/*.so",
                "**/x86_64/*.so",
            )
        }
        resources {
            excludes += setOf(
                "META-INF/DEPENDENCIES",
                "META-INF/LICENSE",
                "META-INF/LICENSE.txt",
                "META-INF/NOTICE",
                "META-INF/NOTICE.txt",
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget.set(JvmTarget.JVM_1_8)
    }
}

flutter {
    source = "../.."
}

baselineProfile {
    // La generación se ejecuta de forma explícita sobre un dispositivo API 33+
    // para que una compilación normal no dependa de tener una TV conectada.
    automaticGenerationDuringBuild = false
    saveInSrc = true
}

dependencies {
    testImplementation("junit:junit:4.13.2")
    implementation("androidx.multidex:multidex:2.0.1")
    implementation("com.google.android.play:app-update:2.1.0")
    implementation("tv.danmaku.ijk.media:ijkplayer-java:0.8.8")
    // Media3 se usa en cine/series para cambio instantaneo de pistas. TV en
    // vivo se enruta internamente a IJK/MediaCodec y conserva un fallback de
    // decoder automatico para cajas sin soporte de hardware suficiente.
    implementation("androidx.media3:media3-exoplayer:1.10.1")
    implementation("androidx.media3:media3-exoplayer-hls:1.10.1")
    implementation("org.jellyfin.media3:media3-ffmpeg-decoder:1.9.0+1")
    implementation("androidx.tvprovider:tvprovider:1.1.0")
    implementation("androidx.profileinstaller:profileinstaller:1.4.1")
    baselineProfile(project(":baselineprofile"))
}

// Flutter genera un registrador Java que tambien enumera plugins declarados en
// dev_dependencies. El cargador Gradle excluye correctamente integration_test
// de release, por lo que una referencia Java directa impediria compilar la app
// de produccion. Sustituirla por carga reflectiva conserva las pruebas en debug
// y hace que release la omita cuando la clase no esta empaquetada.
val patchReleasePluginRegistrant by tasks.registering {
    dependsOn("compileFlutterBuildRelease")
    outputs.upToDateWhen { false }

    doLast {
        val registrant =
            file("src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java")
        if (!registrant.exists()) return@doLast

        val directRegistration =
            "    try {\n" +
                "      flutterEngine.getPlugins().add(new dev.flutter.plugins.integration_test.IntegrationTestPlugin());\n" +
                "    } catch (Exception e) {\n" +
                "      Log.e(TAG, \"Error registering plugin integration_test, dev.flutter.plugins.integration_test.IntegrationTestPlugin\", e);\n" +
                "    }"
        val reflectiveRegistration =
            "    try {\n" +
                "      Class<?> integrationTestPlugin = Class.forName(\"dev.flutter.plugins.integration_test.IntegrationTestPlugin\");\n" +
                "      Object plugin = integrationTestPlugin.getDeclaredConstructor().newInstance();\n" +
                "      flutterEngine.getPlugins().add((io.flutter.embedding.engine.plugins.FlutterPlugin) plugin);\n" +
                "    } catch (ClassNotFoundException ignored) {\n" +
                "      // integration_test solo se empaqueta en compilaciones de prueba.\n" +
                "    } catch (Exception e) {\n" +
                "      Log.e(TAG, \"Error registering optional integration_test plugin\", e);\n" +
                "    }"

        val source = registrant.readText().replace("\r\n", "\n")
        if (source.contains(directRegistration)) {
            registrant.writeText(source.replace(directRegistration, reflectiveRegistration))
        } else if (
            source.contains(
                "new dev.flutter.plugins.integration_test.IntegrationTestPlugin()",
            )
        ) {
            error("No se pudo aislar integration_test del registrador release")
        }
    }
}

tasks.matching { it.name == "compileReleaseJavaWithJavac" }.configureEach {
    dependsOn(patchReleasePluginRegistrant)
}
