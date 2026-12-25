; SPDX-License-Identifier: GPL-3.0-only
; Words, messages and the table of commands.
w_for:          db 'FOR', 0
w_command:      db 'COMMAND', 0
w_in:           db 'IN', 0
w_do:           db 'DO', 0
%ifndef LITE
w_forf:         db 'FOR /F', 0
w_fors:         db ' /S', 0
w_forin:        db ' IN (', 0
w_fordo:        db ') DO ', 0
w_eol:          db 'EOL=', 0
w_skip:         db 'SKIP=', 0
w_delims:       db 'DELIMS=', 0
w_tokens:       db 'TOKENS=', 0
w_usebackq:     db 'USEBACKQ', 0
m_mods:         db 'FDPNXSATZ'
m_dot:          db '.', 0
%endif
w_not:          db 'NOT', 0
w_errorlevel:   db 'ERRORLEVEL', 0
w_exist:        db 'EXIST', 0
w_direxist:     db 'DIREXIST', 0
w_on:           db 'ON', 0
w_off:          db 'OFF', 0
w_exts:         db '.COM', 0, '.EXE', 0, '.BAT', 0, 0
e_path:         db 'PATH', 0
e_with:         db 'EXECUTEWITH', 0
e_prompt:       db 'PROMPT', 0
e_temp:         db 'TEMP', 0
m_autoexec:     db '\AUTOEXEC.BAT'
m_nothing:      db 0
m_ctrlz:        db 0x1A
m_nul:          db '.\NUL', 0
%ifndef LITE
m_lfnx:         db 'x', 0
%endif
m_all:          db '*.*', 0
m_prompt:       db '$P$G', 0
m_version:      db 'LionsDOS 0.4.2', 0
m_days:         db 'Sun', 0, 'Mon', 0, 'Tue', 0, 'Wed', 0, 'Thu', 0, 'Fri', 0, 'Sat', 0
m_on:           db 'on', 0
m_off:          db 'off', 0
m_echois:       db 'ECHO is ', 0
m_breakis:      db 'BREAK is ', 0
m_verifyis:     db 'VERIFY is ', 0
m_pause:        db 'Press any key to continue . . .', 0
m_terminate:    db 'Terminate batch job (Y/N)?', 0
m_badcommand:   db 'Bad command or file name', 13, 10, 0
m_toobig:       db 'Program too big to fit in memory', 13, 10, 0
m_cannotrun:    db 'Cannot execute program', 13, 10, 0
m_nomem:        db 'Out of memory', 13, 10, 0
m_syntax:       db 'Syntax error', 13, 10, 0
m_nolabel:      db 'Label not found', 13, 10, 0
m_nobatch:      db 'Batch file missing', 13, 10, 0
m_notfound:     db 'File not found', 13, 10, 0
m_notfound_:    db 'File not found - ', 0
m_sharing_:     db 'Sharing violation - ', 0
m_denied_:      db 'Access denied  - ', 0
m_nopath_:      db 'Path not found - ', 0
m_pathnf:       db 'Path not found', 13, 10, 0
m_continuing:   db '(continuing ', 0
m_direxists:    db 'Directory already exists', 13, 10, 0
m_baddrive:     db 'Invalid drive specification', 13, 10, 0
m_baddir:       db 'Invalid directory', 13, 10, 0
m_cannotmkdir:  db 'Unable to create directory', 13, 10, 0
m_cannotrmdir:  db 'Invalid path, not directory,', 13, 10
                db 'or directory not empty', 13, 10, 0
m_cannotcreate: db 'File creation error', 13, 10, 0
m_denied:       db 'Access denied', 13, 10, 0
m_needparam:    db 'Required parameter missing', 13, 10, 0
m_dupname:      db 'Duplicate file name or file not found', 13, 10, 0
m_itself:       db 'File cannot be copied onto itself', 13, 10, 0
m_lost:         db 'Content of destination lost before copy', 13, 10, 0
m_badswitch:    db 'Invalid switch - /', 0
m_many:         db 'Too many parameters - ', 0
m_delete:       db ',    Delete (Y/N)?', 0
m_full:         db 'Insufficient disk space', 13, 10, 0
m_readerror:    db 'Read error', 13, 10, 0
m_copied:       db ' file(s) copied', 13, 10, 0
m_sure:         db 'All files in directory will be deleted!', 13, 10
                db 'Are you sure (Y/N)?', 0
m_noenv:        db 'Out of environment space', 13, 10, 0
m_nopath:       db 'No Path', 13, 10, 13, 10, 0
m_volume:       db ' Volume in drive ', 0
m_is:           db ' is ', 0
m_nolabelled:   db ' has no label', 0
m_serial:       db ' Volume Serial Number is ', 0
m_dirof:        db ' Directory of ', 0
m_listed:       db 13, 10, 'Total files listed:', 13, 10, 0
m_files:        db ' file(s) ', 0
m_bytes:        db ' bytes', 13, 10, 0
m_free:         db ' bytes free', 13, 10, 0
m_dir:          db '<DIR>    ', 0
m_curdate:      db 'Current date is ', 0
m_curtime:      db 'Current time is ', 0
m_newdate:      db 13, 10, 'Enter new date (mm-dd-yy): ', 0
m_newtime:      db 13, 10, 'Enter new time: ', 0
m_invdate:      db 13, 10, 'Invalid date', 0
m_invtime:      db 13, 10, 'Invalid time', 0

%macro command 2
                db %1, 0
                dw %2
%endmacro
commands:
        command 'DIR', cmd_dir
        command 'COPY', cmd_copy
        command 'DEL', cmd_del
        command 'ERASE', cmd_del
        command 'REN', cmd_ren
        command 'RENAME', cmd_ren
        command 'TYPE', cmd_type
        command 'CD', cmd_cd
        command 'CHDIR', cmd_cd
        command 'MD', cmd_md
        command 'MKDIR', cmd_md
        command 'RD', cmd_rd
        command 'RMDIR', cmd_rd
        command 'TRUENAME', cmd_truename
files_end:                              ; those before take file names
        command 'GOTO', cmd_goto
        command 'CALL', cmd_call
        command 'SHIFT', cmd_shift
        command 'PAUSE', cmd_pause
        command 'CLS', cmd_cls
        command 'VER', cmd_ver
        command 'VOL', cmd_vol
        command 'DATE', cmd_date
        command 'TIME', cmd_time
        command 'BREAK', cmd_break
        command 'VERIFY', cmd_verify
        command 'CTTY', cmd_ctty
        command 'LH', cmd_lh
        command 'LOADHIGH', cmd_lh
        command 'EXIT', cmd_exit
own_args:                               ; those behind it: /? only as the first word
        command 'IF', cmd_if
        command 'FOR', cmd_for
        command 'REM', cmd_rem
        command 'SET', cmd_set
        command 'PATH', cmd_path
        command 'PROMPT', cmd_prompt
w_echo:                                 ; (its name, for the dispatcher)
        command 'ECHO', cmd_echo
        db 0
