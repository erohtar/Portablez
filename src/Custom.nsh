; Portablez creates these again when Data is reset. No host folder swaps.
${SegmentFile}
${SegmentPre}
    CreateDirectory "$DataDirectory\Profile\AppData\Roaming"
    CreateDirectory "$DataDirectory\Profile\AppData\Local"
    CreateDirectory "$DataDirectory\Profile\Documents"
    CreateDirectory "$DataDirectory\Profile\Downloads"
    CreateDirectory "$DataDirectory\Profile\Desktop"
    CreateDirectory "$DataDirectory\Profile\Pictures"
    CreateDirectory "$DataDirectory\Profile\Music"
    CreateDirectory "$DataDirectory\Profile\Videos"
    CreateDirectory "$DataDirectory\Temp"
    CreateDirectory "$DataDirectory\UserData"
    CreateDirectory "$DataDirectory\Cache"
!macroend
