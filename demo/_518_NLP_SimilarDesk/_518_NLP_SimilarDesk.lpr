program _518_NLP_SimilarDesk;

{
  NLP demo 518 - sentence pair similarity desk.  Lazarus/FPC port of the Delphi VCL
  project S:\NLP_Demo\_518_NLP_SimilarDesk.

  Eight hand written review sentence pairs (four paraphrases, four unrelated) are
  scored with the shipped TF-IDF table and a cosine; the threshold slider moves the
  verdict only, the scores are computed once.

  Startup needs nlp_data (idf + lexicon) and the GBK dictionaries beside the exe;
  every artefact is written next to the executable as <exe>_<what>.<ext>.

  Command line:
    --selftest        score eight pairs, sweep the threshold, export CSV
    --clicks          press every button and sweep the threshold slider
    --shot=<file>     score, capture the window, exit
}

{$MODE DELPHI}{$H+}{$codepage utf8}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, SysUtils,
  _518_SimForm,
  NLPDemo.Kit;

var
  AppForm: TSimForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'NLP 518 SimilarDesk';

  EvidenceBegin;
  InstallCrashLog;
  try
    Application.CreateForm(TSimForm, AppForm);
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
