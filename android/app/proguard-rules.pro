# ProGuard / R8 keep rules for Sitekeeper :app

# Preserve stacktrace metadata & runtime annotations for Play Console deobfuscation and serialization
-keepattributes SourceFile,LineNumberTable,*Annotation*,Signature,InnerClasses,EnclosingMethod

# kotlinx.serialization models, companions, generated $$serializer classes, and custom KSerializers
-keep,includedescriptorclasses class com.chengjinfang.sitekeeper.core.model.**$$serializer { *; }
-keep,includedescriptorclasses class com.chengjinfang.sitekeeper.core.backup.**$$serializer { *; }
-keepclassmembers class com.chengjinfang.sitekeeper.core.model.** {
    *** Companion;
    kotlinx.serialization.KSerializer serializer(...);
}
-keepclassmembers class com.chengjinfang.sitekeeper.core.backup.** {
    *** Companion;
    kotlinx.serialization.KSerializer serializer(...);
}
-keep class com.chengjinfang.sitekeeper.core.model.**$Companion {
    kotlinx.serialization.KSerializer serializer(...);
}
-keep class com.chengjinfang.sitekeeper.core.backup.**$Companion {
    kotlinx.serialization.KSerializer serializer(...);
}
-keep @kotlinx.serialization.Serializable class com.chengjinfang.sitekeeper.core.model.** { *; }
-keep @kotlinx.serialization.Serializable class com.chengjinfang.sitekeeper.core.backup.** { *; }
-keep enum com.chengjinfang.sitekeeper.core.backup.BackupRestoreJournal$State { *; }
-keepclassmembers class * {
    @kotlinx.serialization.SerialName <fields>;
}
-keep class com.chengjinfang.sitekeeper.core.model.** implements kotlinx.serialization.KSerializer { *; }
-keep class com.chengjinfang.sitekeeper.core.backup.** implements kotlinx.serialization.KSerializer { *; }

# Room database, entities, DAOs, and KSP-generated *_Impl classes under :core:database
-keep class * extends androidx.room.RoomDatabase { *; }
-keep class com.chengjinfang.sitekeeper.core.database.SitekeeperDatabase { *; }
-keep class com.chengjinfang.sitekeeper.core.database.SitekeeperDatabase_Impl { *; }
-keep class com.chengjinfang.sitekeeper.core.database.**Dao_Impl { *; }
-keep @androidx.room.Database class com.chengjinfang.sitekeeper.core.database.** { *; }
-keep @androidx.room.Entity class com.chengjinfang.sitekeeper.core.database.** { *; }
-keep @androidx.room.Dao class com.chengjinfang.sitekeeper.core.database.** { *; }

# Manifest-declared services / metadata holders
-keep class androidx.appcompat.app.AppLocalesMetadataHolderService { <init>(); }

# Apache Commons Compress 1.27.1 (only ZIP archive classes are used by :core:backup):
# suppress R8 missing-class warnings for optional codecs/modules not bundled in the release AAB.
-dontwarn org.tukaani.xz.**
-dontwarn org.brotli.dec.**
-dontwarn com.github.luben.zstd.**
-dontwarn org.objectweb.asm.**
-dontwarn org.osgi.framework.**
