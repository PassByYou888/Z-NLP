program _514_NLP_TuneDesk;

{
  NLP demo 514 - new word threshold bench.  Lazarus/FPC port of the Delphi VCL
  project S:\NLP_Demo\_514_NLP_TuneDesk.

  Same miner as demo 513, but the three thresholds are sliders: frequency,
  cohesion and freedom.  Each "apply" is one mining run plus a diff against the
  run it replaces, so the window can show which words only appeared because a
  knob was loosened.

  Startup needs nlp_data\corpus\clean_sentiment_*.txt and
  nlp_data\lexicon\freq_all.txt beside the executable; every artefact is written
  next to it as <exe>_<what>.<ext>.

  Command line (same switches as the Delphi build):
    --selftest        sweep the knobs, verify every claim, export CSV;
                      writes selftest.txt / tune.csv / preview.png / screen.png
    --clicks          press every button for real, write clicks.txt / clicks.png
    --bench=F,P,E     measure one working point, write bench.txt
    --shot=<file>     apply the baseline, capture the window, exit
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _514_TuneForm,
  NLPDemo.Kit;

var
  AppForm: TTuneForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 514 TuneDesk';

  EvidenceBegin;
  InstallCrashLog;
  Application.CreateForm(TTuneForm, AppForm);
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
