-keep,includedescriptorclasses class com.chengjinfang.sitekeeper.core.backup.BackupRestoreJournal$Record$$serializer { *; }
-keep @kotlinx.serialization.Serializable class com.chengjinfang.sitekeeper.core.backup.** { *; }
-keepclassmembers class com.chengjinfang.sitekeeper.core.backup.** {
    *** Companion;
    kotlinx.serialization.KSerializer serializer(...);
}
-keep class com.chengjinfang.sitekeeper.core.backup.**$Companion {
    kotlinx.serialization.KSerializer serializer(...);
}
-keep enum com.chengjinfang.sitekeeper.core.backup.BackupRestoreJournal$State { *; }
