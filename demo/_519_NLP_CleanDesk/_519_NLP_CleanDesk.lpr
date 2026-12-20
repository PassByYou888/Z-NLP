program _519_NLP_CleanDesk;

{
  NLP demo 519 - lexicon clean desk.  Lazarus/FPC port of the Delphi VCL project
  S:\NLP_Demo\_519_NLP_CleanDesk.

  The desk reads learned_sentiment.txt, drops the entries demo 517 would reject
  (single character, ASCII, longer than six characters, stop word, or rarer than
  20 corpus hits), writes the surviving table beside the exe, reloads it into the
  same analyzer and re-scores the same seven review sentences.  Only the lexicon
  changes; tokenizer, negation and degree rules stay identical, so every shift in
  a score comes from a removed word.

  Startup needs nlp_data (lexicon + frequency tables) beside the exe.  Every
  artefact is written next to the executable as <exe>_<what>.<ext>.

  Command line:
    --selftest        run the whole pass, check it, capture the window, exit
    --clicks          run the pass, press every button, sweep nothing, capture
    --shot=<file>     run the pass, capture the window to <file>, exit
    --resize          build the pass, shrink the window to 980x620, capture
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _519_CleanForm,
  NLPDemo.Kit;

var
  AppForm: TCleanForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 519 CleanDesk';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TCleanForm, AppForm);
    AppForm.SetupDemo;
  except
    on E: Exception do
      begin
        EvidenceNote('EXCEPTION ' + E.ClassName + ': ' + E.Message);
        SaveUtf8Text(ExeSideFile('error.log'),
          'EXCEPTION ' + E.ClassName + sLineBreak + E.Message + sLineBreak);
        Halt(1);
      end;
  end;
  EvidenceFinish;
end.
