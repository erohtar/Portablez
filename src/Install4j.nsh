; install4j caches the path to the bundled JVM as one forward-slash key.
; Remember what was absent before launch. Leave pre-existing keys alone.
Var PzJvmPath
Var PzJvmNew
Var PzCacheNew
Var PzEngineNew
Var PzVendorNew
Var PzPrefsNew
Var PzJavaNew

${SegmentPrePrimary}
    ReadEnvStr $PzJvmPath "PAL:AppDir:Forwardslash"
    StrCmp $PzJvmPath "" pz_done
    StrCpy $PzJvmPath "Software\ej-technologies\exe4j\jvms2\$PzJvmPath/Program/jre/bin/java.exe"
    ${IfNot} ${RegistryKeyExists} "HKCU\$PzJvmPath"
        StrCpy $PzJvmNew 1
    ${EndIf}
    ${IfNot} ${RegistryKeyExists} "HKCU\Software\ej-technologies\exe4j\jvms2"
        StrCpy $PzCacheNew 1
    ${EndIf}
    ${IfNot} ${RegistryKeyExists} "HKCU\Software\ej-technologies\exe4j"
        StrCpy $PzEngineNew 1
    ${EndIf}
    ${IfNot} ${RegistryKeyExists} "HKCU\Software\ej-technologies"
        StrCpy $PzVendorNew 1
    ${EndIf}
    ${IfNot} ${RegistryKeyExists} "HKCU\Software\JavaSoft\Prefs"
        StrCpy $PzPrefsNew 1
    ${EndIf}
    ${IfNot} ${RegistryKeyExists} "HKCU\Software\JavaSoft"
        StrCpy $PzJavaNew 1
    ${EndIf}
    pz_done:
!macroend

${SegmentPostPrimary}
    ${If} $PzJvmNew == 1
        DeleteRegKey HKCU "$PzJvmPath"
    ${EndIf}
    ${If} $PzCacheNew == 1
        DeleteRegKey /ifempty HKCU "Software\ej-technologies\exe4j\jvms2"
    ${EndIf}
    ${If} $PzEngineNew == 1
        DeleteRegKey /ifempty HKCU "Software\ej-technologies\exe4j"
    ${EndIf}
    ${If} $PzVendorNew == 1
        DeleteRegKey /ifempty HKCU "Software\ej-technologies"
    ${EndIf}
    ${If} $PzPrefsNew == 1
        DeleteRegKey /ifempty HKCU "Software\JavaSoft\Prefs"
    ${EndIf}
    ${If} $PzJavaNew == 1
        DeleteRegKey /ifempty HKCU "Software\JavaSoft"
    ${EndIf}
!macroend
