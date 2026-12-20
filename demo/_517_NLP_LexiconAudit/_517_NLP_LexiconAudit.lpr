program _517_NLP_LexiconAudit;

{
  NLP demo 517 - sentiment lexicon audit desk.  Lazarus/FPC port of the Delphi
  VCL project S:\NLP_Demo\_517_NLP_LexiconAudit.

  The learned sentiment table is the only thing standing between a review and a
  score, so this desk reads the table itself and reports, rule by rule, how many
  entries a reviewer would throw out: bad lines, duplicates, single characters,
  pure ASCII, over-long entries, stop words, entries below the frequency gate and
  weak weights.

  Startup needs nlp_data\lexicon (learned_sentiment.txt, stopwords_all.txt,
  freq_all.txt); every artefact is written next to the executable as
  <exe>_<what>.<ext>.

  Command line:
    --selftest        audit at gate 20, sweep the gate to 60, export CSV
    --clicks          press every button and drag the gate slider
    --shot=<file>     audit, capture the window, exit
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _517_AuditForm,
  NLPDemo.Kit;

var
  AppForm: TAuditForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 517 LexiconAudit';

  EvidenceBegin;
  InstallCrashLog;
  Application.CreateForm(TAuditForm, AppForm);
  try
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
